# Terraform GitHub OIDC Configuration Update

**Status**: ✅ **COMPLETE - GitHub OIDC is now managed by Terraform**

**Date**: 2026-12-10

---

## What Was Changed

### 1. Added `github_repo` Variable

**File**: `terraform/variables.tf`

```hcl
variable "github_repo" {
  description = "GitHub repository for OIDC (format: owner/repo)"
  type        = string
  default     = "mrityunjay-genai/bluegreen_test"
}
```

**Purpose**: Allow configuring the GitHub repository that can assume the AWS role.

---

### 2. Added GitHub OIDC Resources

**File**: `terraform/main.tf` (Added Section 11 at the end)

#### **Resource 1: GitHub OIDC Provider**
```hcl
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]

  tags = { Name = "${var.project_name}-github-oidc" }
}
```

**What it does**: Registers GitHub's token provider with AWS.

#### **Resource 2: GitHub OIDC Role**
```hcl
resource "aws_iam_role" "github_oidc" {
  name = "${var.project_name}-github-oidc-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          }
          StringLike = {
            "token.actions.githubusercontent.com:sub" = "repo:${var.github_repo}:ref:refs/heads/main"
          }
        }
      }
    ]
  })

  tags = { Name = "${var.project_name}-github-oidc-role" }
}
```

**What it does**: Creates the IAM role that GitHub Actions can assume.

**Trust Policy Explanation**:
- Only GitHub can assume this role (via OIDC)
- Only the specific repository can assume it
- Only the `main` branch can assume it
- No long-lived credentials needed

#### **Resource 3: GitHub OIDC Permissions**
```hcl
resource "aws_iam_role_policy" "github_oidc_policy" {
  name = "${var.project_name}-github-oidc-policy"
  role = aws_iam_role.github_oidc.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:PutImage",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:DescribeRepositories"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:DescribeClusters",
          "ecs:DescribeServices",
          "ecs:DescribeTaskDefinition",
          "ecs:DescribeTasks",
          "ecs:ListTasks",
          "ecs:UpdateService"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "codedeploy:CreateDeployment",
          "codedeploy:GetDeployment",
          "codedeploy:GetDeploymentConfig",
          "codedeploy:ListDeployments"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "iam:PassRole"
        ]
        Resource = [
          aws_iam_role.ecs_execution.arn
        ]
      }
    ]
  })
}
```

**Permissions Granted**:
- **ECR**: Push/pull Docker images
- **ECS**: Update services and query infrastructure
- **CodeDeploy**: Create and monitor deployments
- **IAM**: Pass role to ECS (necessary for task execution)

---

### 3. Added GitHub OIDC Output

**File**: `terraform/outputs.tf`

```hcl
output "github_actions_role_arn" {
  description = "ARN of GitHub Actions OIDC role - used for CI/CD deployments."
  value       = aws_iam_role.github_oidc.arn
}
```

**Output Value**:
```
github_actions_role_arn = "arn:aws:iam::386986622779:role/bluegreen-github-oidc-role"
```

---

## How Resources Were Added

### Manual Creation (Before Terraform)
We manually created the GitHub OIDC resources using AWS CLI:
1. Created OIDC provider
2. Created IAM role with trust policy
3. Attached permissions policy

### Import into Terraform
Then imported them into terraform state:
```bash
# Step 1: Import OIDC Provider
terraform import aws_iam_openid_connect_provider.github \
  arn:aws:iam::386986622779:oidc-provider/token.actions.githubusercontent.com

# Step 2: Import GitHub OIDC Role
terraform import aws_iam_role.github_oidc \
  bluegreen-github-oidc-role

# Step 3: Import Role Policy
terraform import aws_iam_role_policy.github_oidc_policy \
  bluegreen-github-oidc-role:bluegreen-github-oidc-policy
```

### Result
Terraform now manages these resources:
- ✅ Resources imported into state
- ✅ Future changes via `terraform apply`
- ✅ Infrastructure as Code for reproducibility

---

## Verification

### ✅ OIDC Provider
```bash
aws iam list-open-id-connect-providers --profile bluegreen
# Output: arn:aws:iam::386986622779:oidc-provider/token.actions.githubusercontent.com
```

### ✅ GitHub OIDC Role
```bash
aws iam get-role --role-name bluegreen-github-oidc-role --profile bluegreen
# Output: arn:aws:iam::386986622779:role/bluegreen-github-oidc-role
```

### ✅ Terraform Output
```bash
cd terraform && terraform output -raw github_actions_role_arn
# Output: arn:aws:iam::386986622779:role/bluegreen-github-oidc-role
```

---

## Benefits of This Approach

1. **Infrastructure as Code**: Resources are version-controlled and reproducible
2. **Consistency**: Same configuration across environments
3. **Documentation**: Code serves as documentation
4. **Idempotency**: Running `terraform apply` is safe
5. **Easy Updates**: Change permissions or roles in terraform
6. **Team Collaboration**: Changes go through code review

---

## Current Terraform Outputs

```
alerts_topic_arn = "arn:aws:sns:us-east-2:386986622779:bluegreen-alerts"
app_url = "http://bluegreen-alb-1699892208.us-east-2.elb.amazonaws.com"
cloudwatch_dashboard_url = "https://us-east-2.console.aws.amazon.com/cloudwatch/home?region=us-east-2#dashboards:name=bluegreen-overview"
codedeploy_app_name = "bluegreen-app"
codedeploy_group_name = "bluegreen-dg"
ecr_repository_url = "386986622779.dkr.ecr.us-east-2.amazonaws.com/bluegreen"
ecs_cluster_name = "bluegreen-cluster"
ecs_service_name = "bluegreen-service"
github_actions_role_arn = "arn:aws:iam::386986622779:role/bluegreen-github-oidc-role"  ← NEW!
log_group_name = "/ecs/bluegreen"
task_execution_role_arn = "arn:aws:iam::386986622779:role/bluegreen-ecs-execution-role"
test_url = "http://bluegreen-alb-1699892208.us-east-2.elb.amazonaws.com:9000"
```

---

## Next Steps

Now that GitHub OIDC is configured in Terraform:

1. ✅ **Step 5 Ready**: The `deploy.sh` script can now use the `github_actions_role_arn` output
2. ⏭️ **Step 6**: Push code to GitHub (triggers CI/CD)
3. ⏭️ **Steps 7-10**: Continue with deployment pipeline

---

## Files Modified

| File | Changes |
|------|---------|
| `terraform/variables.tf` | Added `github_repo` variable |
| `terraform/main.tf` | Added GitHub OIDC provider, role, and policy (Section 11) |
| `terraform/outputs.tf` | Added `github_actions_role_arn` output |

---

**Status**: ✅ **GitHub OIDC is now fully managed by Terraform**

Ready for Step 6: Push code to GitHub! 🚀
