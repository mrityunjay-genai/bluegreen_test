# Deploy.sh - Blue-Green Deployment Script Notes

## Overview
One-command automation for deploying a complete blue-green deployment system on AWS with GitHub CI/CD integration. The script orchestrates infrastructure setup, containerization, and deployment with comprehensive monitoring.

---

## Key Properties

| Property | Value |
|----------|-------|
| **Purpose** | Automate end-to-end blue-green deployment |
| **Idempotent** | Yes - safe to re-run; Terraform only changes what drifted |
| **AWS Profile** | `bluegreen` |
| **Region** | `us-east-2` |
| **GitHub Repo** | `mrityunjay-genai/bluegreen_test` |
| **Project Name** | `bluegreen` |

---

## 10-Step Deployment Pipeline

### Step 0: Preflight Check
- **Command**: Check git, gh CLI, Docker, AWS, Terraform, Python
- **Verifies**: 
  - All tools installed and on PATH
  - Docker running
  - AWS credentials valid
  - GitHub CLI authenticated
- **Output**: AWS account ID, region, profile confirmation

### Step 1: Run Tests
- **Command**: `python3 -m pytest -q`
- **Purpose**: Never deploy untested code
- **Skip Option**: `--skip-tests`
- **Fail Behavior**: Stops deployment if tests fail

### Step 2: Create ECR Registry
- **Tool**: Terraform (targeted apply)
- **Target**: `aws_ecr_repository.app`
- **Why Separate**: Chicken-and-egg problem - ECS needs an image, image needs registry
- **Output**: ECR registry URL

### Step 3: Build & Push Docker Image
- **Build Command**: `docker build --platform linux/amd64 -t IMAGE:latest`
- **Platform**: `linux/amd64` (critical for Fargate x86 compatibility)
- **Process**:
  1. Authenticate Docker to ECR
  2. Build image with correct platform
  3. Push to registry
- **Fail Behavior**: Stops if build or push fails

### Step 4: Create AWS Infrastructure
- **Tool**: Terraform (full apply)
- **Resources Created**:
  - VPC and subnets
  - Application Load Balancer (ALB)
  - Two target groups (blue & green)
  - Two listeners
  - ECS cluster
  - CodeDeploy service
  - IAM roles
  - GitHub OIDC trust
  - CloudWatch alarms
  - SNS notifications
  - Dashboard
- **Output**: App URL, test URL, role ARN, dashboard URL, log group

### Step 5: Set GitHub Variable
- **Variable**: `AWS_ROLE_ARN`
- **Method**: `gh variable set`
- **Security**: No long-lived AWS keys stored in GitHub; uses OIDC
- **Purpose**: Pipeline trades GitHub identity token for temporary AWS credentials

### Step 6: Push Code to GitHub
- **Trigger**: Commits local changes and pushes to main branch
- **Checks**:
  - Verifies on main branch (production deploy)
  - Checks for uncommitted changes
  - Commits with message "Deploy via deploy.sh"
- **Output**: Git SHA (first 7 chars)

### Step 7: Watch GitHub Actions Pipeline
- **Stages**:
  1. Test
  2. Build
  3. Push to ECR
  4. CodeDeploy blue-green
  5. Smoke test
- **Polling**: 60 iterations × 20 seconds (20 min timeout)
- **Status Display**: Real-time status updates with timestamps
- **Fallback**: Manually triggers workflow if none started automatically

### Step 8: Confirm Blue-Green Swap
- **Checks**: CodeDeploy deployment status
- **Command**: `aws deploy list-deployments` → `aws deploy get-deployment`
- **Safety Net**: If CodeDeploy rolled back, old version still live
- **Output**: Deployment ID and status

### Step 9: Smoke Test Live Site
- **Endpoints Tested**:
  1. `/health` - must return HTTP 200
  2. `/metrics` - must return HTTP 200
  3. `/api/info` - displays live deployment info
- **Retry Logic**: 12 attempts with 5-second intervals (60 seconds total)
- **Fail Behavior**: Dies if `/health` doesn't return 200

### Step 10: Print Summary Links
Displays organized reference links:
- **App Endpoints**: Main page, health, info, metrics, demo endpoints
- **AWS Monitoring**: Dashboard, logs, alarms (with counts)
- **GitHub Pipeline**: Current run, all runs, CodeDeploy view
- **Local Monitoring**: Docker Compose commands for Grafana/Prometheus/Alertmanager

---

## Command Options

```bash
./deploy.sh                              # Full deployment
./deploy.sh --alert-email you@example.com # Email alarms when they fire
./deploy.sh --preflight-only             # Check machine readiness only
./deploy.sh --skip-tests                 # Skip pytest (not recommended)
./deploy.sh --destroy                    # Delete all AWS resources (requires confirmation)
./deploy.sh --aws-profile PROFILE        # Use different AWS profile
./deploy.sh --region REGION              # Use different AWS region
./deploy.sh --github-repo OWNER/REPO     # Use different GitHub repo
./deploy.sh --project-name NAME          # Use different project name
```

---

## Security Features

| Feature | Implementation |
|---------|-----------------|
| **OIDC-based AWS Access** | GitHub identity token → temporary AWS credentials (no long-lived keys) |
| **Local Test First** | pytest runs before any deployment |
| **Blue-Green Safety** | Automatic rollback if deployment fails |
| **Platform Validation** | Docker platform check prevents ARM→x86 mismatch |
| **Terraform State** | Infrastructure as code with version control |

---

## Important Variables

```bash
AWS_PROFILE="bluegreen"
REGION="us-east-2"
GITHUB_REPO="mrityunjay-genai/bluegreen_test"
PROJECT_NAME="bluegreen"
ALERT_EMAIL=""                    # Optional
PREFLIGHT_ONLY=false
SKIP_TESTS=false
DESTROY=false
```

---

## Error Handling

- **set -euo pipefail**: Strict mode - stops on any error
- **Helper Functions**:
  - `die()` - fatal error with message, exit 1
  - `warn()` - warning message
  - `ok()` - success message
  - `info()` - informational message
- **Validation**: Each major step validates success before proceeding

---

## Idempotency Notes

- **Re-running is safe** because Terraform tracks state
- **ECR registry**: Only created if doesn't exist (targeted apply)
- **Infrastructure**: Only changed if drifted from code
- **GitHub variable**: Overwrites if already set
- **Cost**: Approximately $0.05/hour until resources destroyed

---

## Cleanup

```bash
./deploy.sh --destroy
```

Requires confirmation (type "DELETE") and removes:
- Load balancer
- ECS cluster
- ECR registry
- Logs and alarms
- All other AWS resources
