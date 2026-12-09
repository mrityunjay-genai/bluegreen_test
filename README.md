# Blue-Green Deployment on AWS — Windows Tutorial

A tiny FastAPI web app that deploys itself to AWS with **zero downtime** and
**rolls back automatically** if the new version is broken.

Everything is deliberately kept small so it can be explained live in a class.

- **Production link:** http://bluegreen-alb-1202203345.us-east-2.elb.amazonaws.com
- **Green test link:** http://bluegreen-alb-1202203345.us-east-2.elb.amazonaws.com:9000
- **Metrics:** http://bluegreen-alb-1202203345.us-east-2.elb.amazonaws.com/metrics
- **Production dashboard:** [CloudWatch → bluegreen-overview](https://us-east-2.console.aws.amazon.com/cloudwatch/home?region=us-east-2#dashboards:name=bluegreen-overview)
- **Region:** us-east-2 (Ohio, USA)

> The load balancer name changes every time you `terraform destroy` and rebuild.
> Get the current one with `terraform output app_url`.

> Teaching the flow rather than the setup? Read **[FLOW.md](FLOW.md)** — it is the
> end-to-end story with no commands in the way.
>
> Teaching **Monitoring & Observability**? Read **[MONITORING.md](MONITORING.md)** —
> logs, metrics, Prometheus, Grafana, Loki, alerting and tracing basics, all on
> this same app, started with one command.

---

## 0. The one command

Everything in this README, done for you, from nothing to a live monitored site:

```powershell
cd D:\bluegreen
.\deploy.ps1
```

It runs the tests, creates the registry, builds and pushes the image, builds all
the AWS infrastructure, tells GitHub which role to use, pushes your code, watches
the pipeline and the blue-green swap, smoke-tests the result and prints every
link. Roughly 12 minutes the first time. Re-running it is safe.

**What you must set up yourself, once:**

| # | Thing | How |
|---|---|---|
| 1 | The five tools | see section 2 below |
| 2 | Docker Desktop **running** | start it |
| 3 | GitHub login | `gh auth login` |
| 4 | AWS keys | the script asks for them if you have not run `aws configure --profile bluegreen` |

That is all. No AWS key is ever put into GitHub — see section 6.

```powershell
.\deploy.ps1 -PreflightOnly              # just check my machine is ready
.\deploy.ps1 -AlertEmail you@example.com # also email me when an alarm fires
.\deploy.ps1 -Destroy                    # delete everything from AWS
```

---

## 1. What is blue-green, in one paragraph

You run **two copies** of your app behind one load balancer.
The copy serving real users is **blue**. When you release, AWS starts a second
copy — **green** — health-checks it privately on port **9000**, and only when green
answers correctly does it move port **80** traffic from blue to green.
If green never becomes healthy, traffic never moves and users never notice.
That is the whole idea.

```
                    Application Load Balancer
                    ┌──────────────────────────┐
   real users ────► │ :80   production listener │──► BLUE  target group  (live)
                    │                          │
   you, testing ──► │ :9000 test listener       │──► GREEN target group  (new)
                    └──────────────────────────┘
                              CodeDeploy swaps these two
```

---

## 2. What you need on your Windows machine

| Tool | Check it with | Get it |
|---|---|---|
| Python 3.12 | `python --version` | python.org |
| Docker Desktop | `docker info` | docker.com — must be **running** |
| AWS CLI v2 | `aws --version` | aws.amazon.com/cli |
| Terraform | `terraform version` | `choco install terraform` |
| Git | `git --version` | git-scm.com |
| GitHub CLI (optional) | `gh --version` | cli.github.com |

Use **PowerShell** for every command below.

---

## 3. Run it on your laptop first

```powershell
cd D:\bluegreen

python -m pip install -r requirements-dev.txt
python -m pytest -v                       # 11 tests should pass

uvicorn app.main:app --reload --port 8000 # open http://localhost:8000
```

Or the same thing in Docker:

```powershell
docker compose up --build                 # http://localhost:8000
```

Want to see blue and green side by side on your own machine?

```powershell
docker compose --profile green up --build
# blue  -> http://localhost:8000
# green -> http://localhost:9000
```

Want the monitoring stack too — Prometheus, Grafana, Loki, Alertmanager?

```powershell
docker compose --profile obs --profile load up --build
# app       -> http://localhost:8000
# Grafana   -> http://localhost:3000   (no login)
```

That is a class of its own: **[MONITORING.md](MONITORING.md)**.

---

## 4. Point the AWS CLI at your account

```powershell
aws configure
# AWS Access Key ID     : <your key>
# AWS Secret Access Key : <your secret>
# Default region name   : us-east-2
# Default output format : json

aws sts get-caller-identity      # should print your account number
```

---

## 5. Create the AWS infrastructure

There is a small chicken-and-egg problem: ECS cannot start a container until an
image exists, and the image cannot be pushed until ECR exists. So do it in
three steps.

### Step 1 — create only the image registry

```powershell
cd D:\bluegreen\terraform
terraform init
terraform apply -auto-approve "-target=aws_ecr_repository.app"
```

### Step 2 — build the image and push it

```powershell
cd D:\bluegreen

$ACCOUNT = (aws sts get-caller-identity --query Account --output text)
$REGISTRY = "$ACCOUNT.dkr.ecr.us-east-2.amazonaws.com"

$pw = (aws ecr get-login-password --region us-east-2).Trim()
docker login --username AWS --password $pw $REGISTRY

docker build --platform linux/amd64 -t "$REGISTRY/bluegreen:latest" .
docker push "$REGISTRY/bluegreen:latest"
```

> `--platform linux/amd64` matters. Fargate runs x86, and if you are on an ARM
> laptop the image will not start without it.

### Step 3 — create everything else

```powershell
cd D:\bluegreen\terraform
terraform apply -auto-approve
```

This takes about 4 minutes and builds:

| # | Resource | Why |
|---|---|---|
| 1 | VPC `10.0.0.0/16` | private network |
| 2 | Two public subnets | ALB needs two Availability Zones |
| 3 | Internet gateway + route table | lets traffic in and out |
| 4 | Application Load Balancer | the one public entry point |
| 5 | Listener :80 | production traffic |
| 6 | Listener :9000 | green test traffic |
| 7 | Blue target group | one of the two swappable groups |
| 8 | Green target group | the other one |
| 9 | ECR repository | stores Docker images |
| 10 | ECS cluster | where containers run |
| 11 | ECS Fargate service | keeps 2 tasks alive, no servers to manage |
| 12 | ECS task definition | the recipe: image, CPU, memory, env vars |
| 13 | CloudWatch log group | container logs |
| 14 | CodeDeploy application | the deployment engine |
| 15 | CodeDeploy deployment group | the blue-green rules + rollback |
| 16 | ECS execution IAM role | lets ECS pull images and write logs |
| 17 | CodeDeploy IAM role | lets CodeDeploy move ALB traffic |
| 18 | GitHub OIDC provider + role | lets GitHub deploy without stored keys |

`terraform/monitoring.tf` adds the production observability on top of that: an
SNS topic, **5 CloudWatch alarms**, a log metric filter and a CloudWatch
dashboard. Skip it in the deployment class, teach it in
**[MONITORING.md](MONITORING.md) section 10**.

Get your links:

```powershell
terraform output
```

---

## 6. Wire up GitHub Actions

The pipeline logs into AWS with **OIDC** — a short-lived token. **No AWS keys are
ever stored in GitHub.** It only needs to know which role to assume.

```powershell
cd D:\bluegreen\terraform
$ROLE = (terraform output -raw github_actions_role_arn)

cd D:\bluegreen
gh variable set AWS_ROLE_ARN --body $ROLE
```

Or by hand: **GitHub repo → Settings → Secrets and variables → Actions →
Variables → New repository variable**, name `AWS_ROLE_ARN`, value = the role ARN.

### The one gotcha worth knowing about

AWS decides whether to trust GitHub by matching the token's `sub` claim. The
classic form is `repo:owner/repo:ref:refs/heads/main`, but GitHub is migrating
organisations to an **immutable** form that carries numeric IDs:
`repo:owner@174736499/repo@1314977983:ref:refs/heads/main`.

If yours has already migrated, the classic pattern will not match and every
deploy fails with `Not authorized to perform sts:AssumeRoleWithWebIdentity`.
Check which form you get:

```powershell
gh api /repos/euron-tech/bluegreen/actions/oidc/customization/sub
```

Copy whatever follows `repo:` in `sub_claim_prefix` into the
`github_repo_immutable` variable in `terraform/variables.tf` and re-apply.
This repository already has that set, and the trust policy accepts **both**
forms, so it keeps working either way.

---

## 7. The three branches

| Branch | Environment | What the pipeline does |
|---|---|---|
| `dev` | Development | Runs the tests, builds the Docker image. **Never touches AWS.** |
| `test` | Testing | Tests, pushes the image, deploys, verifies on **:9000**. |
| `main` | Production | Tests, pushes, **blue-green deploy on :80** + auto rollback. |

Everyday flow:

```powershell
git checkout dev
# ...make a change...
git commit -am "my change"
git push                      # tests run, nothing deploys

git checkout test
git merge dev
git push                      # deploys to AWS, check it on :9000

git checkout main
git merge test
git push                      # goes live on :80 with zero downtime
```

---

## 8. The classroom demo (this is the good bit)

1. Open the production link on the projector. The page is **BLUE** and refreshes
   itself every 2 seconds.
2. Open `.github/workflows/deploy.yml` and change **one line**:

   ```yaml
   APP_COLOR: green
   ```
3. Commit and push to `main`.
4. Watch the **Actions** tab. When CodeDeploy starts, open
   **AWS Console → CodeDeploy → Deployments** and show the traffic shift live.
5. The projector page flips from **BLUE** to **GREEN** on its own. Nobody
   refreshed. Nobody saw an error page. That is zero-downtime deployment.

### Now demonstrate a rollback

Break the health check on purpose in `app/main.py`:

```python
@app.get("/health")
def health():
    return JSONResponse({"status": "broken"}, status_code=500)
```

Push it. The green tasks start, fail the ALB health check, and **CodeDeploy
refuses to move traffic** and rolls back. The live site stays on the old
version the entire time. The pipeline goes red; your users never find out.

---

## 9. Watching and debugging

The full monitoring lesson — dashboards, alerts, log search, tracing — is
**[MONITORING.md](MONITORING.md)**. On your laptop it is one command:

```powershell
docker compose --profile obs --profile load up --build   # Grafana on :3000
```

On AWS, the quick checks from the terminal:

```powershell
# Is the service healthy?
aws ecs describe-services --cluster bluegreen-cluster --services bluegreen-service --region us-east-2 --query "services[0].{running:runningCount,desired:desiredCount}"

# Are the targets healthy?
aws elbv2 describe-target-health --target-group-arn <blue-or-green-arn> --region us-east-2

# Container logs
aws logs tail /ecs/bluegreen --follow --region us-east-2

# Deployment history
aws deploy list-deployments --application-name bluegreen-app --deployment-group-name bluegreen-dg --region us-east-2

# Only the error lines (the app logs JSON, so you can filter by field)
aws logs filter-log-events --log-group-name /ecs/bluegreen --filter-pattern '{ $.level = "ERROR" }' --region us-east-2

# Is any alarm unhappy?
aws cloudwatch describe-alarms --state-value ALARM --region us-east-2 --query "MetricAlarms[].AlarmName"

# The production dashboard
cd terraform; terraform output cloudwatch_dashboard_url
```

---

## 10. Cost, and how to stop paying

Roughly **$0.05/hour (~$35/month)** — mostly the load balancer and two Fargate
tasks. It is well worth deleting after class:

```powershell
cd D:\bluegreen\terraform
terraform destroy -auto-approve
```

---

## 11. Project layout

```
bluegreen/
├── app/
│   ├── main.py               the endpoints, nothing else
│   ├── observability.py      logs + metrics + request ids (the monitoring class)
│   ├── templates/index.html  the page that shows blue or green
│   └── static/style.css
├── tests/
│   ├── test_app.py           the app tests
│   └── test_observability.py the monitoring tests   (11 in total)
├── monitoring/               the classroom monitoring stack
│   ├── prometheus.yml        what to scrape, how often
│   ├── alerts.yml            3 alert rules
│   ├── alertmanager.yml      where a firing alert goes
│   ├── loki-config.yml       the log store
│   ├── promtail-config.yml   the log collector
│   └── grafana/              datasources + the dashboard, auto-provisioned
├── terraform/
│   ├── versions.tf           provider + version pins
│   ├── variables.tf          things you might change
│   ├── main.tf               all 18 AWS resources, numbered
│   ├── monitoring.tf         CloudWatch alarms, SNS, dashboard
│   ├── outputs.tf            your links
│   └── terraform.tfvars.example
├── .github/workflows/deploy.yml   the CI/CD pipeline
├── scripts/smoke-test.sh     "is the site alive?"
├── appspec.yaml              tells CodeDeploy what to deploy
├── Dockerfile
├── docker-compose.yml
├── requirements.txt
├── requirements-dev.txt
├── Makefile
├── README.md                 you are here
├── FLOW.md                   the end-to-end story for class
└── MONITORING.md             the Monitoring & Observability class module
```

---

## 12. Common problems

| Symptom | Cause | Fix |
|---|---|---|
| `VpcLimitExceeded` | 5 VPCs already in the region | use another region or delete an unused VPC |
| Tasks start then die | image built for ARM | rebuild with `--platform linux/amd64` |
| Targets never healthy | `/health` not returning 200 | `aws logs tail /ecs/bluegreen` |
| Actions: `Not authorized to perform sts:AssumeRoleWithWebIdentity` | `AWS_ROLE_ARN` variable missing, or your org uses GitHub's new **immutable subject claim** | see the note below |
| `terraform apply` wants to change the ECS service every time | expected — that is why `ignore_changes` is set | nothing to do |
| Docker login 400 error | password piped with a newline | use the `.Trim()` form shown in step 2 |
