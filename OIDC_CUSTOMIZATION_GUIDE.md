# OIDC Customization Guide for Other Users

**Question**: Will other users be able to run this project and have OIDC configuration work for them?

**Answer**: ✅ **YES** - But with customization needed

---

## Current Status

### ✅ What's Already Parameterized
The terraform is designed to be **customizable** for different users:

```hcl
variable "github_repo" {
  description = "GitHub repository for OIDC (format: owner/repo)"
  type        = string
  default     = "mrityunjay-genai/bluegreen_test"  ← Can be overridden
}
```

The trust policy uses this variable:
```hcl
"token.actions.githubusercontent.com:sub" = "repo:${var.github_repo}:ref:refs/heads/main"
```

### ⚠️ What Needs Customization

| Item | Current Value | Other User Needs |
|------|---------------|------------------|
| **GitHub Repo** | `mrityunjay-genai/bluegreen_test` | Their own forked repo |
| **GitHub Org** | `mrityunjay-genai` | Their GitHub username/org |
| **deploy.sh** | Hardcoded repo in script | Update script variable |
| **AWS Account** | `386986622779` | Their own AWS account |

---

## Step-by-Step for Other Users

### **Step 1: Fork the Repository**

Other users need to fork this repo to their GitHub account:
```bash
# Instead of:
git clone https://github.com/mrityunjay-genai/bluegreen_test.git

# They would fork to their account:
git clone https://github.com/THEIR-USERNAME/bluegreen_test.git
```

### **Step 2: Update deploy.sh**

**File**: `deploy.sh`

**Current** (Line 35):
```bash
GITHUB_REPO="mrityunjay-genai/bluegreen_test"
```

**Update to**:
```bash
GITHUB_REPO="THEIR-USERNAME/bluegreen_test"
# Example:
GITHUB_REPO="john-doe/bluegreen_test"
```

### **Step 3: Set Terraform Variable (Option A - Via Command Line)**

```bash
# When running terraform:
export AWS_PROFILE=bluegreen
cd terraform

# Option A: Pass via -var flag
terraform apply -auto-approve -input=false \
  -var "github_repo=john-doe/bluegreen_test"
```

### **Step 4: Set Terraform Variable (Option B - Via terraform.tfvars)**

**Create file**: `terraform/terraform.tfvars`

```hcl
github_repo = "john-doe/bluegreen_test"
aws_region  = "us-east-2"
project_name = "bluegreen"
```

Then just run:
```bash
terraform apply -auto-approve -input=false
```

### **Step 5: Run the Deployment**

```bash
export AWS_PROFILE=bluegreen
./deploy.sh --skip-tests
```

---

## Complete Customization Example

### **For User: alice-smith**

**File**: `deploy.sh` (Line 35)
```bash
GITHUB_REPO="alice-smith/bluegreen_test"
```

**File**: `terraform/terraform.tfvars`
```hcl
github_repo = "alice-smith/bluegreen_test"
```

**Terraform Output**:
```
github_actions_role_arn = "arn:aws:iam::123456789012:role/bluegreen-github-oidc-role"
                                       ↑
                                   Their AWS account
```

**GitHub Variable Set**:
```bash
gh variable set AWS_ROLE_ARN \
  --body "arn:aws:iam::123456789012:role/bluegreen-github-oidc-role" \
  --repo "alice-smith/bluegreen_test"
```

---

## Trust Policy Verification

### How the Trust Policy Works

**Terraform Code** (Dynamically Generated):
```hcl
"token.actions.githubusercontent.com:sub" = "repo:${var.github_repo}:ref:refs/heads/main"
```

**Example for alice-smith**:
```hcl
"token.actions.githubusercontent.com:sub" = "repo:alice-smith/bluegreen_test:ref:refs/heads/main"
```

This means:
- ✅ OIDC role can ONLY be assumed from `alice-smith/bluegreen_test`
- ✅ OIDC role can ONLY be assumed from `main` branch
- ✅ Other repos/branches cannot assume the role
- ✅ Each user gets their own isolated role

---

## What Works Without Changes

These will work **automatically** for any user:

| Component | Why It Works |
|-----------|-------------|
| **AWS Infrastructure** | Uses variables (aws_region, project_name) |
| **ECR Registry** | Uses var.project_name |
| **ECS Cluster** | Uses var.project_name |
| **CodeDeploy** | Uses var.project_name |
| **CloudWatch** | Uses var.project_name |
| **OIDC Provider URL** | Same for all GitHub users |
| **Terraform Structure** | No hardcoded values |

---

## What Needs Changes

| Component | Needs Update |
|-----------|-------------|
| **GITHUB_REPO in deploy.sh** | ✅ Update to user's repo |
| **github_repo variable** | ✅ Override with their repo |
| **GitHub variable (AWS_ROLE_ARN)** | ✅ Set in their repo |

---

## Automation: Create a Setup Script

### For Better User Experience

Create **`setup.sh`** to help other users:

```bash
#!/bin/bash
set -euo pipefail

echo "🚀 Blue-Green Deployment Setup for New Users"
echo ""
read -p "Enter your GitHub username or org: " GITHUB_USER
read -p "Enter your GitHub repo name (default: bluegreen_test): " REPO_NAME
REPO_NAME=${REPO_NAME:-bluegreen_test}

GITHUB_REPO="${GITHUB_USER}/${REPO_NAME}"

echo ""
echo "Updating configuration for: $GITHUB_REPO"
echo ""

# Update deploy.sh
sed -i "s|GITHUB_REPO=.*|GITHUB_REPO=\"${GITHUB_REPO}\"|g" deploy.sh
echo "✅ Updated deploy.sh"

# Create terraform.tfvars
cat > terraform/terraform.tfvars << EOF
github_repo = "${GITHUB_REPO}"
