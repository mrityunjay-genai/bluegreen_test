# Files to Customize for Other Users

**Purpose**: Quick reference guide for what needs to be changed when other users want to run this project

**Last Updated**: 2026-12-10

---

## Summary Table

| File | Line/Section | Current Value | Change To | Why |
|------|-------------|---------------|-----------|-----|
| `deploy.sh` | Line 35 | `mrityunjay-genai/bluegreen_test` | `YOUR-USERNAME/bluegreen_test` | Script needs to know your repo |
| `terraform/terraform.tfvars` | (create new file) | N/A | `github_repo = "YOUR-USERNAME/bluegreen_test"` | Terraform needs your repo for OIDC trust |
| `terraform/terraform.tfvars` | (create new file) | N/A | `aws_region = "us-east-2"` | Optional: change region if needed |
| `terraform/terraform.tfvars` | (create new file) | N/A | `project_name = "bluegreen"` | Optional: change project prefix |

---

## Detailed Changes

### **File 1: `deploy.sh`**

**Location**: Root directory

**What to Change**: Line 35

**Current Code**:
```bash
GITHUB_REPO="mrityunjay-genai/bluegreen_test"
```

**Change To**:
```bash
GITHUB_REPO="YOUR-USERNAME/bluegreen_test"
```

**Examples**:
```bash
# Example 1:
GITHUB_REPO="alice-smith/bluegreen_test"

# Example 2:
GITHUB_REPO="bob-jones/bluegreen_test"

# Example 3:
GITHUB_REPO="my-org/bluegreen_test"
```

**Why**: The script uses this variable in multiple places:
- Line 225: Sets GitHub variable
- Line 231: Pushes code
- Line 256-275: Watches GitHub Actions pipeline

---

### **File 2: `terraform/terraform.tfvars` (CREATE NEW)**

**Location**: Create a new file: `terraform/terraform.tfvars`

**Current State**: This file doesn't exist (terraform uses defaults)

**Create File With**:
```hcl
# REQUIRED: Your GitHub repository
github_repo = "YOUR-USERNAME/bluegreen_test"

# OPTIONAL: Change these if needed
aws_region   = "us-east-2"
project_name = "bluegreen"
alert_email  = ""
```

**Examples**:

**Example 1 - Minimal (Required Only)**:
```hcl
github_repo = "alice-smith/bluegreen_test"
```

**Example 2 - Full Customization**:
```hcl
github_repo  = "alice-smith/bluegreen_test"
aws_region   = "us-west-2"
project_name = "my-bluegreen"
alert_email  = "alice@example.com"
```

**Example 3 - Different Organization**:
```hcl
github_repo  = "my-org/bluegreen_test"
project_name = "my-org-bluegreen"
```

**Why**: 
- Terraform reads this file automatically
- Overrides default values in `variables.tf`
- Each user gets isolated infrastructure

---

## Step-by-Step Customization Process

### **For User: alice-smith**

**Step 1: Check Current Files**
```bash
# Current deploy.sh line 35:
grep "GITHUB_REPO=" deploy.sh
# Output: GITHUB_REPO="mrityunjay-genai/bluegreen_test"
```

**Step 2: Edit deploy.sh**
```bash
# Edit line 35:
sed -i 's/GITHUB_REPO="mrityunjay-genai\/bluegreen_test"/GITHUB_REPO="alice-smith\/bluegreen_test"/' deploy.sh

# Verify:
grep "GITHUB_REPO=" deploy.sh
# Output: GITHUB_REPO="alice-smith/bluegreen_test"
```

**Step 3: Create terraform/terraform.tfvars**
```bash
cat > terraform/terraform.tfvars << 'EOF'
github_repo = "alice-smith/bluegreen_test"
