# Step 5 Resolution Guide - GitHub OIDC Configuration

**Step 5 Purpose**: Store AWS role ARN in GitHub so CI/CD pipeline can assume AWS credentials using OIDC (no long-lived keys needed)

**Current Status**: ⚠️ GitHub OIDC role not configured in terraform

---

## Understanding Step 5

### What It Does
```bash
gh variable set AWS_ROLE_ARN --body "$ROLE_ARN" --repo "$GITHUB_REPO"
```

This stores the AWS IAM role ARN in GitHub as a repository variable that GitHub Actions can use.

### Security Model (OIDC)
```
GitHub Actions Workflow
  ↓
  Requests temporary credentials using GitHub identity token
  ↓
  AWS STS AssumeRoleWithWebIdentity
  ↓
  Returns temporary credentials (1-hour expiry)
  ↓
  Terraform can run with AWS_ROLE_ARN to assume role
```

**Benefits**:
- ✅ No long-lived AWS keys stored in GitHub
- ✅ Short-lived credentials (1 hour max)
- ✅ Automatic credential rotation
- ✅ Audit trail of all GitHub Actions access

---

## 🔴 Current Issue

**The terraform configuration doesn't create a GitHub OIDC role.** 

Required terraform resources not found:
- ❌ `aws_iam_openid_connect_provider` (GitHub provider)
- ❌ `aws_iam_role` (GitHub OIDC role)
- ❌ Trust policy for GitHub

---

## ✅ Solution Options

### Option A: Create GitHub OIDC Role Manually (Quick)

If you need Step 5 immediately, create the role manually:

```bash
# 1. Create OIDC Provider
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 \
  --profile bluegreen

# 2. Create IAM Role with GitHub Trust
cat > /tmp/trust-policy.json << 'TRUST_EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::386986622779:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:mrityunjay-genai/bluegreen_test:ref:refs/heads/main"
        }
      }
    }
  ]
}
TRUST_EOF

aws iam create-role \
  --role-name github-oidc-role \
  --assume-role-policy-document file:///tmp/trust-policy.json \
  --profile bluegreen

# 3. Attach permissions policy
cat > /tmp/permissions.json << 'PERM_EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "sts:AssumeRole",
        "ecr:*",
        "ecs:*",
        "codedeploy:*",
        "s3:*"
      ],
      "Resource": "*"
    }
  ]
}
PERM_EOF

aws iam put-role-policy \
  --role-name github-oidc-role \
  --policy-name github-oidc-policy \
  --policy-document file:///tmp/permissions.json \
  --profile bluegreen

# 4. Get the role ARN
ROLE_ARN=$(aws iam get-role --role-name github-oidc-role --profile bluegreen --query 'Role.Arn' --output text)
echo "Role ARN: $ROLE_ARN"

# 5. Set GitHub variable
gh variable set AWS_ROLE_ARN --body "$ROLE_ARN" --repo mrityunjay-genai/bluegreen_test

# 6. Verify
gh variable get AWS_ROLE_ARN --repo mrityunjay-genai/bluegreen_test
```

---

### Option B: Add to Terraform (Recommended for Production)

Add these resources to `terraform/main.tf`:

```hcl
# GitHub OIDC Provider
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]

  tags = { Name = "${var.project_name}-github-oidc" }
}

# GitHub OIDC Role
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

# Permissions for GitHub to deploy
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
          "ecr:CompleteLayerUpload"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:*",
          "codedeploy:*"
        ]
        Resource = "*"
      }
    ]
  })
}
```

Add to `terraform/outputs.tf`:

```hcl
output "github_actions_role_arn" {
  description = "ARN of GitHub Actions OIDC role"
  value       = aws_iam_role.github_oidc.arn
}
```

Then apply:
```bash
export AWS_PROFILE=bluegreen
cd terraform
terraform apply -auto-approve
```

---

## 📝 Step 5 Execution

Once you have the role ARN, run Step 5:

```bash
ROLE_ARN="arn:aws:iam::386986622779:role/github-oidc-role"  # Replace with actual ARN
GITHUB_REPO="mrityunjay-genai/bluegreen_test"

gh variable set AWS_ROLE_ARN --body "$ROLE_ARN" --repo "$GITHUB_REPO"
```

Verify it was set:
```bash
gh variable get AWS_ROLE_ARN --repo mrityunjay-genai/bluegreen_test
```

---

## 🔐 GitHub Actions Workflow Integration

The GitHub Actions workflow will then use this:

```yaml
# In .github/workflows/deploy.yml
jobs:
  deploy:
    runs-on: ubuntu-latest
    permissions:
      id-token: write
      contents: read
    steps:
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_ROLE_ARN }}
          aws-region: us-east-2
      
      # Now can use AWS CLI/Terraform
      - run: terraform apply -auto-approve
```

---

## ✅ Verification Checklist

- [ ] GitHub OIDC provider created in AWS
- [ ] GitHub OIDC role created with trust policy
- [ ] Role has necessary permissions (ECR, ECS, CodeDeploy)
- [ ] GitHub variable `AWS_ROLE_ARN` set
- [ ] GitHub Actions workflow can read the variable
- [ ] Testing: GitHub Actions successfully assumes role

---

## Recommended Next Steps

1. **For immediate testing**: Use Option A (manual creation)
2. **For production**: Use Option B (add to terraform)
3. **After Step 5 complete**: Run remaining steps (6-10)

---

## Troubleshooting

| Issue | Solution |
|-------|----------|
| `gh variable` command fails | Ensure `gh` CLI is authenticated: `gh auth login` |
| Wrong role ARN format | Should be: `arn:aws:iam::ACCOUNT:role/ROLE_NAME` |
| GitHub Actions can't assume role | Check trust policy allows your GitHub repo |
| Step 5 script can't find ROLE_ARN | Verify terraform outputs include `github_actions_role_arn` |

