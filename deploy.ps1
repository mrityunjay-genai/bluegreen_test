<#
================================================================================
  ONE COMMAND. FROM NOTHING TO A LIVE, MONITORED, BLUE-GREEN DEPLOYMENT.

      .\deploy.ps1

  What it does, in order:

      0. checks your tools and your AWS + GitHub logins
      1. runs the tests locally         (never deploy something you did not test)
      2. creates the ECR registry       (terraform, targeted)
      3. builds and pushes the image    (chicken-and-egg: ECS needs an image)
      4. creates all the AWS infra      (terraform, everything else)
      5. tells GitHub which role to use (the OIDC role ARN)
      6. commits and pushes to main     (this is what triggers CI/CD)
      7. watches the GitHub Actions run (tests -> build -> CodeDeploy)
      8. watches the blue-green swap    (CodeDeploy shifting traffic)
      9. smoke-tests the live site
     10. prints every link you need

  Re-running it is safe. Terraform only changes what drifted.

  Other ways to run it:
      .\deploy.ps1 -AlertEmail you@example.com   also email you when an alarm fires
      .\deploy.ps1 -PreflightOnly                just check my machine is ready
      .\deploy.ps1 -SkipTests                    skip the local pytest run
      .\deploy.ps1 -Destroy                      delete everything from AWS
================================================================================
#>

param(
    [string] $AwsProfile = "bluegreen",
    [string] $Region     = "us-east-2",
    [string] $GitHubRepo = "euron-tech/bluegreen_test",
    [string] $ProjectName = "bluegreen",
    [string] $AlertEmail = "",
    [switch] $PreflightOnly,
    [switch] $SkipTests,
    [switch] $Destroy
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$TfDir    = Join-Path $RepoRoot "terraform"

# ---------------------------------------------------------------- helpers ----
function Step($n, $text) {
    Write-Host ""
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
    Write-Host ("  STEP {0}  {1}" -f $n, $text) -ForegroundColor Cyan
    Write-Host ("=" * 78) -ForegroundColor DarkCyan
}
function Ok($text)   { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Info($text) { Write-Host "  ...    $text" -ForegroundColor Gray }
function Warn($text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Die($text) {
    Write-Host ""
    Write-Host "  [FAILED] $text" -ForegroundColor Red
    Write-Host ""
    exit 1
}
function NeedExitZero($what) {
    if ($LASTEXITCODE -ne 0) { Die "$what (exit code $LASTEXITCODE)" }
}
function Have($cmd) {
    $null -ne (Get-Command $cmd -ErrorAction SilentlyContinue)
}

# Terraform and the AWS CLI both read this. Set once, here.
$env:AWS_PROFILE = $AwsProfile
$env:AWS_REGION  = $Region

# =============================================================================
Step 0 "Checking your machine, your AWS login and your GitHub login"
# =============================================================================

foreach ($tool in @("git", "gh", "docker", "aws", "terraform", "python")) {
    if (-not (Have $tool)) { Die "'$tool' is not installed or not on PATH. See README section 2." }
    Ok "$tool found"
}

docker info --format "{{.ServerVersion}}" *> $null
if ($LASTEXITCODE -ne 0) { Die "Docker Desktop is installed but not running. Start it and try again." }
Ok "Docker is running"

# --- AWS: if this profile has no working credentials, ask for them once ------
$identity = aws sts get-caller-identity --profile $AwsProfile --output json 2>$null
if ($LASTEXITCODE -ne 0) {
    Warn "AWS profile '$AwsProfile' is not set up (or its keys expired)."
    Write-Host ""
    Write-Host "  Paste the keys from AWS Console -> IAM -> Users -> Security credentials." -ForegroundColor Yellow
    $keyId  = Read-Host "  AWS Access Key ID"
    $secure = Read-Host "  AWS Secret Access Key" -AsSecureString
    $secret = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                  [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))

    aws configure set aws_access_key_id     $keyId  --profile $AwsProfile
    aws configure set aws_secret_access_key $secret --profile $AwsProfile
    aws configure set region                $Region --profile $AwsProfile
    aws configure set output                json    --profile $AwsProfile

    $identity = aws sts get-caller-identity --profile $AwsProfile --output json 2>$null
    if ($LASTEXITCODE -ne 0) { Die "Those AWS keys were rejected." }
}
$account = ($identity | ConvertFrom-Json).Account
$who     = ($identity | ConvertFrom-Json).Arn
Ok "AWS account $account  ($who)"
Ok "Region $Region, profile '$AwsProfile'"

# --- GitHub ------------------------------------------------------------------
gh auth status *> $null
if ($LASTEXITCODE -ne 0) { Die "You are not logged in to GitHub. Run:  gh auth login" }
Ok "GitHub CLI is logged in"

$registry = "$account.dkr.ecr.$Region.amazonaws.com"
$image    = "$registry/$ProjectName"

if ($PreflightOnly) {
    Write-Host ""
    Ok "Preflight passed. Your machine is ready. Run .\deploy.ps1 to deploy."
    exit 0
}

# =============================================================================
if ($Destroy) {
    Step "X" "DELETING EVERYTHING FROM AWS"
    Write-Host "  This removes the load balancer, ECS, ECR, logs, alarms - everything." -ForegroundColor Yellow
    $answer = Read-Host "  Type DELETE to confirm"
    if ($answer -ne "DELETE") { Die "Not confirmed. Nothing was deleted." }

    Push-Location $TfDir
    terraform destroy -auto-approve -input=false
    $code = $LASTEXITCODE
    Pop-Location
    if ($code -ne 0) { Die "terraform destroy failed" }
    Ok "All AWS resources deleted. You are no longer paying for this."
    exit 0
}

# =============================================================================
Step 1 "Running the tests locally (never deploy what you have not tested)"
# =============================================================================
if ($SkipTests) {
    Warn "Skipped because you passed -SkipTests"
} else {
    Push-Location $RepoRoot
    python -m pip install -q -r requirements-dev.txt
    python -m pytest -q
    $code = $LASTEXITCODE
    Pop-Location
    if ($code -ne 0) { Die "Tests failed. Fix them before deploying - that is the point of them." }
    Ok "All tests passed"
}

# =============================================================================
Step 2 "Creating the ECR registry (terraform, just this one resource)"
# =============================================================================
# Chicken and egg: ECS cannot start without an image, and the image cannot be
# pushed without a registry. So the registry is created first, on its own.
Push-Location $TfDir
terraform init -input=false | Out-Null
NeedExitZero "terraform init failed"
terraform apply -auto-approve -input=false "-target=aws_ecr_repository.app" | Out-Null
$code = $LASTEXITCODE
Pop-Location
if ($code -ne 0) { Die "Could not create the ECR repository" }
Ok "ECR registry ready: $image"

# =============================================================================
Step 3 "Building the Docker image and pushing it to ECR"
# =============================================================================
Push-Location $RepoRoot
Info "logging Docker in to ECR"
# Windows note: the usual "... | docker login --password-stdin" pipe fails here
# with a 400 Bad Request, because Windows PowerShell re-encodes the piped text
# and appends a newline. .Trim() plus --password is the form that works. Docker
# prints an "insecure" warning about it - on a laptop, for a token that expires
# in 12 hours, that is fine.
$pw = (aws ecr get-login-password --region $Region --profile $AwsProfile).Trim()
docker login --username AWS --password $pw $registry
NeedExitZero "docker login to ECR failed"

# --platform linux/amd64 matters: Fargate is x86. On an ARM laptop the image
# would build fine and then refuse to start in the cloud.
Info "building (this takes a minute the first time)"
docker build --platform linux/amd64 -t "${image}:latest" .
NeedExitZero "docker build failed"
docker push "${image}:latest"
NeedExitZero "docker push failed"
Pop-Location
Ok "Image pushed"

# =============================================================================
Step 4 "Creating all the AWS infrastructure (terraform)"
# =============================================================================
# VPC, subnets, ALB, two target groups, two listeners, ECS, CodeDeploy, IAM,
# the GitHub OIDC trust, CloudWatch alarms, SNS and the dashboard.
Push-Location $TfDir
if ($AlertEmail -ne "") {
    Info "alarms will be emailed to $AlertEmail (confirm the email AWS sends you)"
    terraform apply -auto-approve -input=false -var "alert_email=$AlertEmail"
} else {
    terraform apply -auto-approve -input=false
}
$code = $LASTEXITCODE
if ($code -ne 0) { Pop-Location; Die "terraform apply failed" }

$appUrl   = (terraform output -raw app_url).Trim()
$testUrl  = (terraform output -raw test_url).Trim()
$roleArn  = (terraform output -raw github_actions_role_arn).Trim()
$dashUrl  = (terraform output -raw cloudwatch_dashboard_url).Trim()
$logGroup = (terraform output -raw log_group_name).Trim()
Pop-Location
Ok "Infrastructure ready"
Ok "App URL: $appUrl"

# =============================================================================
Step 5 "Telling GitHub which AWS role the pipeline may assume"
# =============================================================================
# NOTE: no AWS access key is ever stored in GitHub. The pipeline trades a
# short-lived GitHub identity token for temporary AWS credentials (OIDC).
Push-Location $RepoRoot
gh variable set AWS_ROLE_ARN --body $roleArn --repo $GitHubRepo
NeedExitZero "could not set the AWS_ROLE_ARN variable in GitHub"
Ok "GitHub variable AWS_ROLE_ARN = $roleArn"

# =============================================================================
Step 6 "Sending the code to GitHub (this is what starts CI/CD)"
# =============================================================================
$branch = (git rev-parse --abbrev-ref HEAD).Trim()
if ($branch -ne "main") {
    Warn "You are on branch '$branch', not 'main'. Only main does a production deploy."
}

$dirty = git status --porcelain
if ($dirty) {
    Info "committing your local changes"
    git add -A
    git commit -q -m "Deploy via deploy.ps1"
    NeedExitZero "git commit failed"
    Ok "Committed"
} else {
    Info "working tree is clean, nothing new to commit"
}

$sha = (git rev-parse HEAD).Trim()
git push origin $branch
NeedExitZero "git push failed"
Ok "Pushed $($sha.Substring(0,7)) to origin/$branch"

# =============================================================================
Step 7 "Watching the GitHub Actions pipeline"
# =============================================================================
# Find the run for the commit we just pushed. If the remote already had this
# commit, no run starts on its own - so we start one by hand.
$run = $null
for ($i = 0; $i -lt 12; $i++) {
    $runs = gh run list --repo $GitHubRepo --branch $branch --limit 10 --json databaseId,headSha,status,conclusion | ConvertFrom-Json
    $run = $runs | Where-Object { $_.headSha -eq $sha } | Select-Object -First 1
    if ($run) { break }
    Start-Sleep -Seconds 5
}
if (-not $run) {
    Info "no run started automatically (nothing new to build) - starting one manually"
    gh workflow run deploy.yml --repo $GitHubRepo --ref $branch
    Start-Sleep -Seconds 10
    for ($i = 0; $i -lt 12; $i++) {
        $runs = gh run list --repo $GitHubRepo --branch $branch --limit 5 --json databaseId,headSha,status,conclusion | ConvertFrom-Json
        $run = $runs | Select-Object -First 1
        if ($run) { break }
        Start-Sleep -Seconds 5
    }
}
if (-not $run) { Die "Could not find a GitHub Actions run to watch. Check $($GitHubRepo)/actions" }

$runId = $run.databaseId
Ok "Run $runId started:  https://github.com/$GitHubRepo/actions/runs/$runId"
Info "stages: test -> build -> push to ECR -> CodeDeploy blue-green -> smoke test"

$conclusion = ""
for ($i = 0; $i -lt 60; $i++) {
    $r = gh run view $runId --repo $GitHubRepo --json status,conclusion | ConvertFrom-Json
    Write-Host ("         {0:HH:mm:ss}  {1}" -f (Get-Date), $r.status) -ForegroundColor DarkGray
    if ($r.status -eq "completed") { $conclusion = $r.conclusion; break }
    Start-Sleep -Seconds 20
}
if ($conclusion -ne "success") {
    Warn "The pipeline did not succeed (conclusion: '$conclusion')."
    Warn "If CodeDeploy rolled back, that is the safety net working - the OLD version is still live."
    Warn "See the logs:  gh run view $runId --repo $GitHubRepo --log-failed"
    Die "Pipeline failed"
}
Ok "Pipeline succeeded"

# =============================================================================
Step 8 "Confirming the blue-green swap that CodeDeploy just performed"
# =============================================================================
$dep = aws deploy list-deployments --application-name "$ProjectName-app" `
        --deployment-group-name "$ProjectName-dg" --region $Region --profile $AwsProfile `
        --query "deployments[0]" --output text
if ($dep -and $dep -ne "None") {
    $status = aws deploy get-deployment --deployment-id $dep --region $Region --profile $AwsProfile `
              --query "deploymentInfo.status" --output text
    Ok "CodeDeploy $dep -> $status"
} else {
    Info "no CodeDeploy deployment found yet"
}

# =============================================================================
Step 9 "Smoke-testing the live site"
# =============================================================================
$healthy = $false
for ($i = 1; $i -le 12; $i++) {
    $code = curl.exe -s -o NUL -w "%{http_code}" "$appUrl/health"
    if ($code -eq "200") { $healthy = $true; break }
    Info "attempt $i/12: got HTTP $code, retrying in 5s"
    Start-Sleep -Seconds 5
}
if (-not $healthy) { Die "$appUrl/health never returned 200" }
Ok "/health   200"

$metrics = curl.exe -s -o NUL -w "%{http_code}" "$appUrl/metrics"
if ($metrics -ne "200") { Die "/metrics returned HTTP $metrics - monitoring is broken" }
Ok "/metrics  200"

$info = curl.exe -s "$appUrl/api/info"
Ok "live: $info"

# =============================================================================
Step 10 "Everything is up. Here is your class."
# =============================================================================
$alarms = aws cloudwatch describe-alarms --alarm-name-prefix $ProjectName --region $Region `
          --profile $AwsProfile --query "length(MetricAlarms)" --output text

Write-Host ""
Write-Host "  THE APP" -ForegroundColor Cyan
Write-Host "    page ................ $appUrl"
Write-Host "    health .............. $appUrl/health"
Write-Host "    info ................ $appUrl/api/info"
Write-Host "    metrics ............. $appUrl/metrics"
Write-Host "    slow (demo) ......... $appUrl/api/slow"
Write-Host "    error (demo) ........ $appUrl/api/error"
Write-Host "    green test listener . $testUrl"
Write-Host ""
Write-Host "  MONITORING ON AWS  ($alarms alarms)" -ForegroundColor Cyan
Write-Host "    dashboard ........... $dashUrl"
Write-Host "    logs ................ https://$Region.console.aws.amazon.com/cloudwatch/home?region=$Region#logsV2:log-groups/log-group/`$252Fecs`$252F$ProjectName"
Write-Host "    alarms .............. https://$Region.console.aws.amazon.com/cloudwatch/home?region=$Region#alarmsV2:"
Write-Host "    tail logs here ...... aws logs tail $logGroup --follow --region $Region --profile $AwsProfile"
Write-Host ""
Write-Host "  THE PIPELINE" -ForegroundColor Cyan
Write-Host "    this run ............ https://github.com/$GitHubRepo/actions/runs/$runId"
Write-Host "    all runs ............ https://github.com/$GitHubRepo/actions"
Write-Host "    CodeDeploy .......... https://$Region.console.aws.amazon.com/codesuite/codedeploy/applications/$ProjectName-app/deployment-groups/$ProjectName-dg?region=$Region"
Write-Host ""
Write-Host "  THE MONITORING CLASS ON YOUR LAPTOP  (see MONITORING.md)" -ForegroundColor Cyan
Write-Host "    docker compose --profile obs --profile load up --build"
Write-Host "    Grafana ............. http://localhost:3000    (no login)"
Write-Host "    Prometheus .......... http://localhost:9090"
Write-Host "    Alertmanager ........ http://localhost:9093"
Write-Host ""
Write-Host "  WHEN CLASS IS OVER" -ForegroundColor Yellow
Write-Host "    .\deploy.ps1 -Destroy       (this costs about `$0.05/hour until you do)"
Write-Host ""
Ok "Done."
