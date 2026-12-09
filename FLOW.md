# End-to-End Flow — the version you explain in class

No commands here. This is the story: what happens, in what order, and why.
Follow it top to bottom and the whole project makes sense.

---

## Part 1 — The problem we are solving

The old way of releasing software:

```
stop the app  →  install the new version  →  start the app
                        ↑
                users see an error page here
```

Two things are wrong with it:

1. **Downtime.** Users hit an error while you swap versions.
2. **No way back.** If the new version is broken, you are already broken in
   production and now you must fix it under pressure.

Blue-green deployment removes both problems.

---

## Part 2 — The idea, in one picture

Run **two** copies of the app. Only one gets real traffic.

```
                     Application Load Balancer
                     ┌───────────────────────────┐
   real users  ────► │ :80    production listener │───► BLUE  target group   v1  ← LIVE
                     │                            │
   only you    ────► │ :9000  test listener       │───► GREEN target group   v2  ← being checked
                     └───────────────────────────┘
```

- **Blue** is the version your users are on right now.
- **Green** is the new version, running but private.
- When green proves it is healthy, the load balancer moves **:80** from blue to green.
- The move is instant, at the load balancer. No container restarts. **No downtime.**
- If green never becomes healthy, **:80 never moves**. Users stay on blue and
  never learn anything went wrong.

The colours are not fixed roles — they swap every release. Whoever is live is
"blue" for that release.

---

## Part 3 — The pieces, and what each one is for

Explain them in this order; each one answers a question the previous one raises.

| # | Piece | The question it answers |
|---|---|---|
| 1 | **FastAPI app** | What are we shipping? A page plus a `/health` endpoint. |
| 2 | **Docker image** | How do we ship it identically everywhere? |
| 3 | **ECR** | Where do images live? A private registry in your AWS account. |
| 4 | **ECS Fargate** | What runs the container? AWS, with no servers for you to manage. |
| 5 | **Task definition** | What is the recipe? Image + CPU + memory + env vars. |
| 6 | **ECS service** | Who keeps 2 copies alive if one dies? |
| 7 | **ALB** | How does the internet reach the containers? One public door. |
| 8 | **Blue + green target groups** | Two lists of containers, so we can swap between them. |
| 9 | **Listener :80** | The door real users come through. |
| 10 | **Listener :9000** | The door *you* come through to test green privately. |
| 11 | **CodeDeploy** | Who actually performs the swap, and undoes it if it goes wrong? |
| 12 | **GitHub Actions** | Who does all of this automatically when I `git push`? |
| 13 | **GitHub OIDC** | How does GitHub log into AWS without storing a password? |
| 14 | **Terraform** | Who built all of the above, and can rebuild it identically? |

---

## Part 4 — The `/health` endpoint is the hero

It is three lines of code and it is the most important part of the project.

```python
@app.get("/health")
def health():
    return {"status": "healthy", "version": APP_VERSION, "color": APP_COLOR}
```

- The **load balancer** calls it every 15 seconds.
- Two 200s in a row → the container is marked **healthy**.
- Three failures in a row → marked **unhealthy**.
- **CodeDeploy will not shift traffic to a target group that is not healthy.**

So the automatic rollback is not magic. It is just: *"a container that cannot
say it is healthy never receives users."*

---

## Part 5 — The three environments

One codebase. Three branches. The branch decides **how far the code travels**.

```
   dev branch                test branch               main branch
  ┌────────────┐            ┌────────────┐            ┌────────────┐
  │ run tests  │  merge →   │ run tests  │  merge →   │ run tests  │
  │ build image│            │ build+push │            │ build+push │
  │            │            │ deploy     │            │ BLUE-GREEN │
  │ STOP.      │            │ check :9000│            │ live on :80│
  │ no AWS.    │            │            │            │ auto-rollbk│
  └────────────┘            └────────────┘            └────────────┘
   DEVELOPMENT                 TESTING                  PRODUCTION
```

| Branch | Environment | Purpose | Touches AWS? |
|---|---|---|---|
| `dev` | Development | Fast feedback. Did I break a test? | No |
| `test` | Testing | Does it actually run on real AWS? Verify on `:9000`. | Yes |
| `main` | Production | Real users. Zero downtime, automatic rollback. | Yes |

Code only ever moves **forward**: `dev → test → main`. Nothing reaches
production without passing through the two gates before it.

---

## Part 6 — What happens on `git push` to main, step by step

This is the heart of the class. Walk through all 10 steps.

```
 1.  You             git push origin main
        │
 2.  GitHub Actions  workflow starts
        │
 3.  ├─ Run pytest ─────────────────► fails? STOP. Nothing deployed.
        │
 4.  ├─ Log in to AWS using OIDC
        │  GitHub proves who it is; AWS hands back a 1-hour token.
        │  No password is stored anywhere.
        │
 5.  ├─ docker build + docker push to ECR
        │  tagged with the git commit SHA, so every image is traceable
        │
 6.  ├─ Read the task definition that is running right now,
        │  swap in the new image, register it as a new revision
        │
 7.  ├─ Tell CodeDeploy: "deploy this revision"
        │
 8.  │      CodeDeploy starts GREEN tasks (the new version)
        │      │
        │      ├─ attaches them to the GREEN target group
        │      ├─ exposes them on listener :9000
        │      └─ waits for the ALB health check to pass
        │            │
        │            ├─ HEALTHY  ──► moves :80 from BLUE to GREEN
        │            │               waits 1 minute, then kills BLUE
        │            │
        │            └─ UNHEALTHY ─► :80 NEVER MOVES.
        │                            Kills GREEN, deployment fails,
        │                            users stayed on BLUE the whole time.
        │
 9.  ├─ Smoke test: curl the live /health endpoint
        │
10.  └─ Pipeline green. Users saw zero downtime.
```

**The sentence to say out loud:** *"Traffic only moves after the new version has
already proven it works. That is why there is no downtime and why rollback is
automatic."*

---

## Part 7 — Why OIDC instead of AWS keys

The old way: paste an AWS access key into GitHub Secrets.

- It never expires.
- Anyone who can read your secrets owns your AWS account.
- Rotating it is a chore, so nobody does it.

The OIDC way, which this project uses:

```
GitHub Actions ──"I am the repo euron-tech/bluegreen, branch main"──► AWS
AWS checks the signature and the trust policy
AWS ──"here is a token, valid for 1 hour"──► GitHub Actions
```

- **Nothing** secret is stored in GitHub.
- The token expires by itself.
- The IAM trust policy says `repo:euron-tech/bluegreen:*` — no other repository
  in the world can assume that role.

---

## Part 8 — Why Terraform

Every AWS resource in this project is described in `terraform/main.tf`.

- **Reproducible** — one command rebuilds the entire stack, identically.
- **Reviewable** — infrastructure changes show up in a pull request diff.
- **Deletable** — `terraform destroy` removes everything, so the class does not
  leave a bill behind.
- **Documentation that cannot go stale** — the file *is* the infrastructure.

The one subtlety worth pointing out:

```hcl
lifecycle {
  ignore_changes = [task_definition, load_balancer, desired_count]
}
```

After the first deploy, **CodeDeploy** owns those three fields, not Terraform.
Without this line, every `terraform apply` would fight with your pipeline and
undo your last release.

---

## Part 9 — The live demo script

**Setup:** production link open on the projector. The page says **BLUE** and
refreshes itself every 2 seconds.

1. *"This is running on AWS right now. Two containers, behind a load balancer."*
2. Change one line in `.github/workflows/deploy.yml`: `APP_COLOR: green`
3. `git push origin main`
4. Show the **Actions** tab: tests → build → push → deploy.
5. Show **AWS Console → CodeDeploy → Deployments**: the traffic-shifting bar.
6. Point at the projector. The page turns **GREEN** on its own.
   *"Nobody refreshed. Nobody saw an error. That is zero downtime."*

**Then break it on purpose** — make `/health` return 500, push, and narrate:

> *"Green started. The load balancer asked it if it was healthy. It said no.
> So CodeDeploy refused to move the traffic and threw green away. Look at the
> projector — still the old version, still working. Our users never found out."*

That contrast is the entire lesson.

---

## Part 10 — "How do you know it worked?"

Everything above is a *claim*: zero downtime, automatic rollback, users never
noticed. A student is right to ask how you know.

You know because you can see it:

| The claim | The graph that proves it |
|---|---|
| "Zero downtime" | traffic never touches zero during the swap |
| "Users saw no errors" | the error-rate panel stays flat |
| "It got no slower" | p95 latency stays flat |
| "The new version is live" | the version/colour panel changes |
| "The rollback protected us" | the old version keeps serving throughout |

That is observability, and it is its own class module:
**[MONITORING.md](MONITORING.md)** — logs, metrics, Prometheus, Grafana, Loki,
alerting and tracing, all on this same app.

> Deployment strategy without monitoring is a promise.
> With monitoring it is a fact.

---

## Part 11 — Five questions students always ask

**Why two subnets?**
An Application Load Balancer must span at least two Availability Zones. It is a
hard AWS requirement, and it is also how you survive a data-centre failure.

**Why port 9000?**
So you can look at the new version before your users can. It is an ordinary
listener pointed at the green target group instead of the blue one.

**What happens to the old containers?**
CodeDeploy keeps them alive for 1 minute after the switch, then terminates
them. During that minute a rollback is instant.

**Does the database get blue-greened too?**
No — and this is the real-world catch. Both versions share one database, so
schema changes must be backward compatible. Add columns; do not rename them.

**Why is Fargate better than EC2 here?**
No servers to patch, size, or scale. You describe a container and AWS runs it.
For a class demo it removes about 80% of the moving parts.

---

## One-slide summary

> Push code → tests run → image built and pushed to ECR → CodeDeploy starts the
> new version alongside the old one → the load balancer health-checks it
> privately on :9000 → **only if it is healthy** does :80 move across → old
> version terminated a minute later.
>
> **Healthy? Users get the new version, with zero downtime.
> Unhealthy? Traffic never moves, and nobody notices.**
