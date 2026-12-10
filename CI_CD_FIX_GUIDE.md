# ⚠️ Why Steps 6-7-8 Failed & How to Fix CI/CD

**Date**: 2026-12-10  
**Status**: Steps 6-7-8 blocked by missing setup

---

## 🚨 What Happened

### Step 6 Failed: Git Push Blocked
```
fatal: could not read Username for 'https://github.com': No such device or address
[warn] Git push failed - this may be due to network restrictions in sandbox
```

**Reason**: Cannot push to GitHub from sandbox environment (network restricted)

### Step 7 Failed: No GitHub Actions Run
**Reason**: Step 6 didn't push code, so no GitHub Actions were triggered

### Step 8 Failed: No CodeDeploy Deployment
**Reason**: Step 7 didn't run, so no CodeDeploy deployment was created

---

## ✅ What You Need to Do (3 Steps)

### **Step 1: Get Your GitHub OIDC Role ARN**

The terraform already created this. Get it now:

```bash
cd terraform
terraform output github_actions_role_arn
```

**Output Example**:
```
arn:aws:iam::386986622779:role/bluegreen-github-oidc-role
```

**Save this value** - you'll need it next.

---

### **Step 2: Create GitHub Secret `AWS_ROLE_ARN`**

In your GitHub repository (`mrityunjay-genai/bluegreen_test`), add a secret:

#### **Via GitHub UI:**
1. Go to: **Settings** → **Secrets and variables** → **Actions**
2. Click **New repository secret**
3. **Name**: `AWS_ROLE_ARN`
4. **Value**: Paste the ARN from Step 1
5. Click **Add secret**

#### **Via GitHub CLI:**
```bash
gh secret set AWS_ROLE_ARN --body "arn:aws:iam::386986622779:role/bluegreen-github-oidc-role" \
  --repo "mrityunjay-genai/bluegreen_test"
```

---

### **Step 3: Push Code to GitHub**

The workflow is now fixed (uses OIDC instead of static credentials).

**Push your changes:**

```bash
# Commit the workflow fix
git add .github/workflows/deploy.yml
git commit -m "Fix GitHub Actions workflow to use OIDC instead of static credentials"

# Push to GitHub
git push origin main
```

---

## 🔄 What Happens After Push

1. **Step 6 (Automatic)** ✅
   - Code pushed to GitHub
   - Triggers GitHub Actions workflow

2. **Step 7 (Automatic)** ✅
   - GitHub Actions runs:
     - Tests pass
     - Docker image built
     - Image pushed to ECR
     - CodeDeploy triggered

3. **Step 8 (Automatic)** ✅
   - CodeDeploy performs blue-green swap:
     - Starts new (green) tasks
     - Health checks them on :9000
     - Moves :80 traffic to green
     - If health check fails, automatically rolls back
     - Terminates old (blue) tasks after 1 minute

---

## 📋 Verification Checklist

### ✅ Before Push
- [ ] Terraform created the OIDC role (check with `terraform output`)
- [ ] Got the ARN value
- [ ] Created GitHub secret `AWS_ROLE_ARN`
- [ ] Workflow file uses OIDC (`role-to-assume: ${{ secrets.AWS_ROLE_ARN }}`)

### ✅ After Push
- [ ] Check GitHub: https://github.com/mrityunjay-genai/bluegreen_test/actions
- [ ] Workflow runs: **Blue-Green CI/CD**
- [ ] All 3 stages complete:
  - ✅ Test and build (runs on main)
  - ✅ Deploy to AWS (runs after test passes)
  - ✅ Smoke test (final verification)

### ✅ During Deployment
- [ ] Check CloudWatch: https://us-east-2.console.aws.amazon.com/cloudwatch/home?region=us-east-2#dashboards:name=bluegreen-overview
- [ ] Watch traffic move from blue to green
- [ ] Check application responds: `curl http://bluegreen-alb-*.elb.amazonaws.com`

---

## 🔧 Troubleshooting

### **GitHub Actions shows "Failed"**

**Check the logs:**
1. Go to: https://github.com/mrityunjay-genai/bluegreen_test/actions
2. Click the failed run
3. Expand steps to see errors

**Common Issues:**

| Error | Cause | Fix |
|-------|-------|-----|
| `Role not found` | OIDC role doesn't exist | Run `terraform apply` again |
| `Secret not set` | `AWS_ROLE_ARN` not in repo | Add secret in GitHub UI |
| `Health check failed` | Application crashed | Check CloudWatch logs |
| `No such provider` | Terraform OIDC not created | Run `terraform apply` |

---

## 🌳 Architecture: How CI/CD Works

```
┌─────────────────────┐
│  You push to GitHub │
│   (branch: main)    │
└──────────┬──────────┘
           ↓
┌─────────────────────────┐
│  GitHub Actions Runs    │
│  - Test code            │
│  - Build Docker image   │
│  - Push to ECR          │
└──────────┬──────────────┘
           ↓
┌─────────────────────────┐
│  AWS CodeDeploy         │
│  - Start green tasks    │
│  - Health check :9000   │
│  - Move :80 traffic     │
│  - Terminate blue       │
└──────────┬──────────────┘
           ↓
┌─────────────────────────┐
│  Smoke Tests Run        │
│  - Check /health        │
│  - Check /metrics       │
│  - Check /api/info      │
└──────────┬──────────────┘
           ↓
┌─────────────────────────┐
│  ✅ DEPLOYED            │
│  Zero downtime!         │
└─────────────────────────┘
```

---

## 🔐 Security: Why OIDC is Better

### ❌ Old Way (Static Credentials)
- Need to store AWS access key + secret
- Keys stored in GitHub secrets
- Can be compromised, leaked, need rotation
- Visible in audit logs if exposed

### ✅ New Way (OIDC)
- No keys stored anywhere
- GitHub signs requests with OIDC token
- AWS verifies the token is from GitHub
- Each request is temporary (1 hour max)
- More secure, audit-friendly, no rotation needed

**How it works**:
1. GitHub Actions generates a unique token
2. GitHub signs it (proves it's from GitHub)
3. GitHub sends it to AWS
4. AWS checks: "Is this really from GitHub? Is it from the right repo?"
5. AWS returns temporary credentials
6. GitHub Actions uses them, then they expire

---

## 📊 Expected Result

After fix and push:

| Component | Status |
|-----------|--------|
| **GitHub Actions** | ✅ Runs automatically on push |
| **ECR Image** | ✅ New version pushed |
| **ECS Tasks** | ✅ Green (new) tasks start |
| **Health Checks** | ✅ Both blue and green responding |
| **Traffic** | ✅ Moved from blue to green |
| **Application** | ✅ New version live on :80 |
| **Downtime** | ✅ ZERO (seamless swap) |

---

## 🚀 To Test the Fix

**Create a test deployment**:

```bash
# Option 1: Edit the workflow demo switch
# File: .github/workflows/deploy.yml, line 30
# Change: APP_COLOR: blue  →  APP_COLOR: green

# Then push:
git add .github/workflows/deploy.yml
git commit -m "Demo: change app color to green"
git push origin main

# Watch it deploy in GitHub Actions
# See the app change color live with ZERO downtime
```

---

## ✅ Verification Command

After everything is set up:

```bash
# Check the app is running
ALB_URL="http://bluegreen-alb-1699892208.us-east-2.elb.amazonaws.com"

# Should return blue or green (depending on latest deployment)
curl $ALB_URL/api/info

# Example output:
# {"version":"1.0.0","color":"green","environment":"production","hostname":"..."}
```

---

**Next Steps**:
1. ✅ Run Step 1: Get ARN
2. ✅ Run Step 2: Create secret
3. ✅ Run Step 3: Push code
4. ✅ Watch it deploy automatically on GitHub Actions
5. ✅ See zero-downtime deployment in action!

---

**Questions?**
- Check GitHub Actions logs: https://github.com/mrityunjay-genai/bluegreen_test/actions
- Check CloudWatch dashboard: https://us-east-2.console.aws.amazon.com/cloudwatch/home?region=us-east-2#dashboards:name=bluegreen-overview
- Check application: `curl http://bluegreen-alb-1699892208.us-east-2.elb.amazonaws.com/health`
