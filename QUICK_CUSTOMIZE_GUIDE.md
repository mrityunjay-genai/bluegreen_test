# Quick Customization Guide - 2 Files Only!

## For Other Users: What to Change

---

## 🎯 TL;DR - 2 Simple Changes

**New User: alice-smith**

### Change 1: Edit `deploy.sh` (Line 35)

**Before:**
```bash
GITHUB_REPO="mrityunjay-genai/bluegreen_test"
```

**After:**
```bash
GITHUB_REPO="alice-smith/bluegreen_test"
```

### Change 2: Create `terraform/terraform.tfvars`

**File Content:**
```hcl
github_repo = "alice-smith/bluegreen_test"
```

**That's it!** ✅

---

## One-Liner Setup

```bash
# Replace ALICE-USERNAME with actual username
sed -i 's/mrityunjay-genai/ALICE-USERNAME/g' deploy.sh && \
echo 'github_repo = "ALICE-USERNAME/bluegreen_test"' > terraform/terraform.tfvars
```

---

## Files Reference

| File | Action | Why |
|------|--------|-----|
| `deploy.sh` | Change line 35 | Script needs correct GitHub repo |
| `terraform/terraform.tfvars` | Create new file | Terraform needs OIDC trust config |
| **All other files** | **NO CHANGES** | Everything else uses variables |

---

## ✅ Verification (3 Commands)

```bash
# 1. Check deploy.sh has YOUR repo (not mrityunjay-genai)
grep "GITHUB_REPO=" deploy.sh

# 2. Check terraform.tfvars exists
ls -la terraform/terraform.tfvars

# 3. Check it has YOUR repo
cat terraform/terraform.tfvars
```

---

## Ready to Deploy

```bash
export AWS_PROFILE=bluegreen
./deploy.sh --skip-tests
```

---

## Real Examples

### User: alice-smith
```bash
GITHUB_REPO="alice-smith/bluegreen_test"
```

### User: bob-jones
```bash
GITHUB_REPO="bob-jones/bluegreen_test"
```

### Organization: my-org
```bash
github_repo = "my-org/bluegreen_test"
```

---

## What Gets Customized Automatically

✅ AWS OIDC role (isolated per user)  
✅ GitHub OIDC trust policy (repo-specific)  
✅ ECR registry (project-namespaced)  
✅ ECS cluster (project-namespaced)  
✅ All 33 resources (complete isolation)  

---

**See `FILES_TO_CUSTOMIZE.md` for detailed documentation**

