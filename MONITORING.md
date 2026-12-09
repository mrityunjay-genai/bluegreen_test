# Monitoring & Observability — the classroom module

The blue-green project answers *"how do we ship without downtime?"*
This module answers the next question: **"how do we know it is actually working?"**

Everything runs on the same laptop, with one command, in about two minutes.

---

## 0. One command, five tools

```powershell
cd D:\bluegreen
docker compose --profile obs --profile load up --build
```

That starts the app, the whole monitoring stack, **and** a fake-traffic generator
so no graph is ever flat while you are talking.

> Already running something on port 8000? Set `$env:APP_PORT = "8080"` first and
> open http://localhost:8080 instead. Nothing else changes — Prometheus and the
> load generator reach the app *inside* the Docker network, not through that port.

| Open this | What it is | Login |
|---|---|---|
| http://localhost:8000 | the app | — |
| http://localhost:8000/metrics | the raw numbers Prometheus reads | — |
| http://localhost:3000 | **Grafana** — the dashboard you teach from | none needed |
| http://localhost:9090 | **Prometheus** — the database + alert rules | — |
| http://localhost:9093 | **Alertmanager** — where firing alerts arrive | — |
| http://localhost:3100 | **Loki** — logs (you look at these through Grafana) | — |

Stop it all with `docker compose --profile obs --profile load down`.
Nothing is saved to disk, so every class starts clean.

---

## 1. The idea, in one slide

> **Monitoring** is watching the questions you already knew to ask.
> **Observability** is being able to answer the ones you didn't.

You get there with **three kinds of data**, and nothing else:

| Pillar | Question it answers | What it looks like | Who stores it here |
|---|---|---|---|
| **Logs** | *What happened?* | `{"level":"INFO","path":"/api/info","status":200}` | Loki (AWS: CloudWatch Logs) |
| **Metrics** | *How much? How fast?* | `http_requests_total 1423` | Prometheus (AWS: CloudWatch Metrics) |
| **Traces** | *Where did the time go?* | request `a3f9c1` → auth → db | a request id (AWS: X-Ray) |

And you only ever draw **four numbers** — the *golden signals*:

```
1. TRAFFIC     how many requests            "is anybody there?"
2. ERRORS      how many are failing         "is it working?"
3. LATENCY     how long they take           "is it fast?"
4. SATURATION  how full the system is       "how long until it breaks?"
```

The Grafana dashboard in this project has exactly those four panels, in that
order. If students remember nothing else, that is enough.

---

## 2. Where each syllabus topic lives in this repo

Teach straight down this table. Each row is one file you can open on the projector.

| # | Topic | Open this file | Then do this |
|---|---|---|---|
| 1 | Logging fundamentals | `app/observability.py` → section 1 | look at a JSON log line in Grafana |
| 2 | Metrics collection | `app/observability.py` → section 2 | open http://localhost:8000/metrics |
| 3 | Prometheus | `monitoring/prometheus.yml` | run a query at :9090 |
| 4 | Grafana | `monitoring/grafana/…/bluegreen.json` | the dashboard at :3000 |
| 5 | Loki | `monitoring/promtail-config.yml` | search logs in Grafana → Explore |
| 6 | Alerting systems | `monitoring/alerts.yml` | break the app, watch it fire |
| 7 | Distributed tracing basics | `app/observability.py` → section 3 | follow one `request_id` through the logs |
| 8 | Production observability | `terraform/monitoring.tf` | the CloudWatch dashboard + alarms |

---

## 3. Logging fundamentals

**The rule:** print to **stdout**, as **JSON**, one line per event. Never to a file.
The app has no idea Loki exists — the platform picks the lines up. That is why
the same code works on a laptop, in Docker, and on ECS.

Open `app/observability.py` and read the 10-line `JsonFormatter`. That is all
"structured logging" means: same field names every time, so a machine can filter.

```json
{"time":"2026-07-30T10:14:02","level":"INFO","message":"GET /api/info -> 200",
 "request_id":"9f2c41ab77e0","method":"GET","path":"/api/info","status":200,"duration_ms":1.8}
```

Say this out loud: *"`grep` works on the left-hand version, but you cannot graph
it, alert on it, or ask for the 95th percentile. That is why we log JSON."*

| Level | Use it for | Wakes someone up? |
|---|---|---|
| DEBUG | detail you only want while hunting a bug | no |
| INFO | normal events (a request was served) | no |
| WARNING | it recovered, but somebody should look | no |
| ERROR | this request failed | maybe |
| CRITICAL | the service is down | yes |

---

## 4. Metrics collection

A metric is a **number over time**. There are only four types, and section 2 of
`app/observability.py` has one of each:

| Type | Meaning | Example here |
|---|---|---|
| **Counter** | only goes up | `http_requests_total` |
| **Gauge** | goes up and down | `http_requests_in_progress` |
| **Histogram** | counts into buckets, so you can ask for a percentile | `http_request_duration_seconds` |
| **Summary** | percentiles calculated in the app (rarely what you want) | — |

Open http://localhost:8000/metrics. It is a **plain text page**. Show them that
there is no magic: the app just prints numbers, and Prometheus reads the page.

### The one mistake everybody makes: cardinality

We label metrics with the **route** (`/api/info`), never the real URL.

```
GOOD  http_requests_total{path="/user"}            -> 1 time series
BAD   http_requests_total{path="/user?id=8213"}    -> 1 time series PER USER
```

Every unique label value is a new series. That is how people accidentally take
their own monitoring system down. Say it once, they will never forget it.

---

## 5. Prometheus

**Prometheus pulls.** It walks up to the app every 5 seconds and reads
`/metrics`. The app pushes nothing, knows nothing, and does not care.

```
Prometheus  ──GET /metrics──►  app        (every 5s, this is called a "scrape")
```

Open `monitoring/prometheus.yml` — it fits on one screen. Then open
http://localhost:9090/targets and show the app listed as **UP**. That page is
the first thing to check when a dashboard goes blank.

Now type queries into http://localhost:9090/graph:

| Query | In English |
|---|---|
| `http_requests_total` | the raw counter — a big ugly number |
| `rate(http_requests_total[1m])` | **requests per second** — what you actually want |
| `sum by (status) (rate(http_requests_total[1m]))` | requests per second, split by status code |
| `histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket[1m])))` | 95% of requests are faster than this |
| `up{job="bluegreen-app"}` | 1 = alive, 0 = not answering |

The key sentence: *"a counter is useless on its own — you always wrap it in
`rate()` to ask **how fast is it growing**."*

---

## 6. Grafana

Grafana stores nothing. It asks Prometheus for numbers and Loki for logs, and
draws the answers. Both datasources are already configured from
`monitoring/grafana/provisioning/datasources/datasources.yml`, so there is
nothing to set up in class.

Open http://localhost:3000 → **Dashboards** → **Blue-Green - Golden Signals**.

Six panels: traffic, errors, latency, saturation, which version is live, and the
live log stream. Click **Edit** on any panel to show the class that a panel is
*just a query plus a picture*.

---

## 7. Loki

Loki is *"Prometheus, but for log lines"*. The one idea that matters:

> Loki indexes the **labels** of a log stream (`service="app"`), not the words
> inside the lines. That is why it is cheap. You filter by label first, then
> search the text.

The app never talks to Loki. **Promtail** does — it asks Docker which containers
exist, reads their stdout, and pushes the lines across
(`monitoring/promtail-config.yml` — three relabel rules and a URL).

```
app (stdout) ──► Docker ──► Promtail ──► Loki ──► Grafana
```

In Grafana → **Explore** → datasource **Loki**, try these in order:

| LogQL query | What it does |
|---|---|
| `{service="app"}` | every line from the app |
| `{service="app"} \|= "error"` | lines containing the word "error" |
| `{service="app"} \| json` | parse the JSON — now the fields are real fields |
| `{service="app"} \| json \| level="ERROR"` | only errors, by field |
| `{service="app"} \| json \| duration_ms > 500` | only slow requests |
| `sum(rate({service="app"} \| json \| level="ERROR" [1m]))` | **logs turned into a metric** |

That last one is the punchline: the same data, asked a different way.

---

## 8. Alerting systems

Nobody watches dashboards at 3am. Alerts watch them for you.

Open `monitoring/alerts.yml`. Three rules, four fields each:

```yaml
- alert: HighErrorRate
  expr: ... > 0.05     # the question, asked every 5 seconds
  for: 30s             # must stay true for 30s  <- this kills false alarms
  labels:  { severity: warning }        # WHO gets told, HOW loudly
  annotations: { summary: "..." }       # WHAT a human reads at 3am
```

Then the split students always ask about:

| Tool | Job |
|---|---|
| **Prometheus** | decides an alert is firing |
| **Alertmanager** | groups it, silences it, routes it to Slack / email / PagerDuty |

### Live demo — three alerts in three minutes

Keep http://localhost:9090/alerts open. Green → **PENDING** (the `for:` window) → **FIRING**.

```powershell
# 1. HighErrorRate - keep hammering the deliberately broken endpoint for 90s
$stop = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $stop) { curl.exe -s -o NUL http://localhost:8000/api/error }

# 2. SlowRequests - the endpoint that sleeps ~1 second, also for 90s
$stop = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $stop) { curl.exe -s -o NUL http://localhost:8000/api/slow }

# 3. AppDown - just kill the app (fires after 15s)
docker compose stop app
docker compose start app        # and it resolves itself
```

Keep them running for the full 90 seconds. Stop early and the burst falls out of
the 1-minute window, the alert resolves, and you lose the punchline.

Each time an alert reaches FIRING, refresh http://localhost:9093 — it is sitting
in Alertmanager. In real life that is the moment Slack pings.

**The golden rule of alerting:** alert on **symptoms users feel** (slow, failing,
down), not on causes (CPU at 91%). An alert nobody acts on must be deleted.

### A real mistake, worth showing them

The obvious way to alarm on "is it up?" is to watch the healthy container count
of the **blue** target group. In a blue-green system that alarm is *wrong*: the
moment green goes live, blue is legitimately empty and the alarm screams
forever while the site is perfectly healthy. Two weeks later nobody reads it.

So `terraform/monitoring.tf` alarms on **503s from the load balancer** instead —
what a user actually experiences when there is nothing healthy to serve them.
Same question, asked about the symptom rather than the machinery.

---

## 9. Distributed tracing basics

Start from the problem: one user click touches six services. Which one was slow?
Logs from six machines cannot tell you — unless they share an id.

Section 3 of `app/observability.py` does the simplest possible version:

1. Every request gets an id (`9f2c41ab77e0`).
2. That id goes into **every log line** the request produces.
3. It comes back in the **`X-Request-ID`** response header.
4. If the request came in **with** an id, we reuse it instead of making a new one.

Step 4 is the whole concept. Show it live:

```powershell
curl.exe -i -s http://localhost:8000/api/info | Select-String "x-request-id"

# now pretend we are the service that called us, and pass our own id in
curl.exe -s -H "X-Request-ID: demo-trace-42" http://localhost:8000/api/error
```

Then in Grafana → Explore → Loki:

```
{service="app"} | json | request_id="demo-trace-42"
```

Every line for that one request, and nothing else. Say: *"a real tracing tool
(OpenTelemetry, Jaeger, AWS X-Ray) adds two things on top of this — a start/stop
time per step, and a parent-child link between steps. That gives you the waterfall
picture. But the id travelling along is the idea, and you just built it."*

| Word | Meaning |
|---|---|
| **trace** | one request's whole journey |
| **span** | one step of that journey (one service, one query) |
| **trace id** | the id shared by every span — ours is `request_id` |
| **propagation** | passing that id to the next service (our step 4) |

---

## 10. Production observability — the same lesson on AWS

On the laptop we installed everything. On AWS most of it already exists.

| On your laptop | On AWS (`terraform/monitoring.tf`) |
|---|---|
| Promtail → Loki | the `awslogs` log driver → **CloudWatch Logs** |
| Prometheus scraping | **CloudWatch Metrics** — the ALB and ECS report themselves |
| Grafana dashboard | a **CloudWatch dashboard** |
| Prometheus rules + Alertmanager | **CloudWatch alarms** → **SNS** → your inbox |
| — | **X-Ray** for real traces (not used here) |

`terraform apply` now also creates:

| Resource | Why it is in the lesson |
|---|---|
| 5 CloudWatch alarms | up / failing / slow / saturated / error log lines |
| — *and one trap avoided* | see the comment above the `no_healthy_targets` alarm |
| SNS topic (+ optional email) | where an alarm actually goes |
| A log **metric filter** | counts `level="ERROR"` lines → turns **logs into a metric** |
| A CloudWatch dashboard | the same golden signals, plus blue vs green healthy hosts |

### The lesson nobody teaches: how fresh is your data?

On your laptop Prometheus scrapes every **5 seconds**, so an alert reacts almost
instantly. CloudWatch does not work like that — the load balancer publishes its
metrics **a few minutes late**.

That difference is not cosmetic. A 1-minute alarm window on an ALB metric
evaluates a period the data has not arrived for yet, concludes everything is
fine, and **never looks at that minute again**. The outage happens; the alarm
stays green. We hit exactly that while building this, so:

| Alarm | Window | Why |
|---|---|---|
| the three ALB / ECS alarms | 5 minutes | wide enough to absorb the publishing delay |
| `bluegreen-error-log-lines` | 1 minute | log data arrives within seconds |

So for the *live* demo on AWS, use the **log-based** alarm — it reacts in about a
minute. Ask the class the question every alert deserves: *"how old is the number
this alarm is looking at?"*

Get your links, and set an email address if you want the alarm to arrive:

```powershell
cd D:\bluegreen\terraform
terraform apply -auto-approve -var="alert_email=you@example.com"
terraform output cloudwatch_dashboard_url
```

Watching production from the terminal:

```powershell
# tail the JSON logs coming out of the containers
aws logs tail /ecs/bluegreen --follow --region us-east-2

# only the errors, by field - the same idea as LogQL, different syntax
aws logs filter-log-events --log-group-name /ecs/bluegreen `
  --filter-pattern '{ $.level = "ERROR" }' --region us-east-2

# one request's whole story, anywhere in the fleet
aws logs filter-log-events --log-group-name /ecs/bluegreen `
  --filter-pattern '{ $.request_id = "9f2c41ab77e0" }' --region us-east-2

# is any alarm unhappy right now?
aws cloudwatch describe-alarms --state-value ALARM --region us-east-2 `
  --query "MetricAlarms[].AlarmName"
```

Cost note: 5 alarms ≈ **$0.50/month**, the dashboard is free (first 3), logs are
pennies at this volume. `terraform destroy` removes it all with everything else.

---

## 11. The 15-minute live demo, in order

| Min | Do this | Say this |
|---|---|---|
| 0 | `docker compose --profile obs --profile load up --build` | "one command, five tools" |
| 2 | open http://localhost:8000/metrics | "the app just prints numbers on a page" |
| 4 | open http://localhost:9090/targets | "Prometheus pulls that page every 5 seconds" |
| 5 | run `rate(http_requests_total[1m])` at :9090 | "counters are useless without `rate()`" |
| 7 | open the Grafana dashboard | "traffic, errors, latency, saturation" |
| 9 | hammer `/api/error`, watch the error panel climb | "this is the number the alert watches" |
| 11 | :9090/alerts → PENDING → FIRING → :9093 | "`for: 30s` is what stops false alarms" |
| 13 | Loki: `{service="app"} \| json \| level="ERROR"` | "metrics say *something* broke, logs say *what*" |
| 14 | Loki: filter by one `request_id` | "that is tracing, in its simplest form" |

### The finale: tie it back to blue-green

Leave the Grafana dashboard on the projector and run the colour-flip deployment
from **README section 8**. During the swap the class watches, live:

- the **"WHICH VERSION IS LIVE"** panel change from `blue - v1.0.0` to `green - …`
- the **traffic** panel never touch zero — that is what zero-downtime *looks like*
- the **latency** and **error** panels stay flat — proof, not a promise

Then break `/health` on purpose and deploy again: CodeDeploy rolls back, and the
dashboard shows that **users never saw it**. Observability is how you know your
deployment strategy actually worked.

---

## 12. Common problems

| Symptom | Cause | Fix |
|---|---|---|
| Grafana panels say "No data" | Prometheus is not scraping | http://localhost:9090/targets — is the app **UP**? |
| Logs panel is empty | Promtail cannot reach the Docker socket | `docker compose logs promtail`; Docker Desktop must be running |
| `{service="app"}` returns nothing | compose project is not named `bluegreen` | run from `D:\bluegreen`, or edit the `keep` rule in `promtail-config.yml` |
| Graphs are flat | no traffic | add `--profile load`, or refresh the page a few times |
| Alert stuck at PENDING | that is correct | it must stay true for the `for:` window first |
| `port is already allocated` on 8000 | another project of yours owns that port | `$env:APP_PORT = "8080"` before `docker compose up`, then use http://localhost:8080 |
| Port 3000 / 9090 already in use | something else is running | stop it, or change the left-hand port in `docker-compose.yml` |
| `/metrics` is public on AWS | it is, on purpose, for the demo | in production put it on a private port or behind auth |
