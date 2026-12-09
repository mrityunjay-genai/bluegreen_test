"""The whole Monitoring & Observability lesson, in one small file.

Read it top to bottom in class. There are only three ideas:

  1. LOGS    - one line of JSON per request. Answers "what happened?"
  2. METRICS - numbers on /metrics for Prometheus. Answers "how much, how fast?"
  3. TRACES  - one id that follows a request everywhere. Answers "where did it go?"

Everything is written to stdout. The app never knows about Prometheus, Loki or
CloudWatch - the platform collects it. That separation is the whole trick.
"""

import json
import logging
import sys
import time
import uuid

from fastapi import Request, Response
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)

# =============================================================================
# 1. LOGS
#
# A log nobody can search is not observability. So we print JSON: one line,
# one event, always the same field names. Then a machine can filter on them
# (`level="ERROR"`) instead of a human reading the screen.
# =============================================================================


class JsonFormatter(logging.Formatter):
    """Turn one log record into one line of JSON."""

    def format(self, record):
        event = {
            "time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S"),
            "level": record.levelname,
            "message": record.getMessage(),
        }
        # Anything passed as log.info("...", extra={"fields": {...}}).
        event.update(getattr(record, "fields", {}))
        return json.dumps(event)


log = logging.getLogger("app")


def _setup_logging():
    handler = logging.StreamHandler(sys.stdout)  # stdout, never a file
    handler.setFormatter(JsonFormatter())
    log.handlers = [handler]
    log.setLevel(logging.INFO)
    log.propagate = False


# =============================================================================
# 2. METRICS
#
# Four metric types, one example of each. This is the entire Prometheus data
# model - there is nothing else to learn.
# =============================================================================

# COUNTER - only ever goes up. "How many requests have we answered?"
REQUESTS = Counter(
    "http_requests_total",
    "Total HTTP requests answered.",
    ["method", "path", "status"],
)

# HISTOGRAM - counts requests into duration buckets, so we can ask for a
# percentile later ("95% of requests were faster than X").
LATENCY = Histogram(
    "http_request_duration_seconds",
    "How long each request took.",
    ["method", "path"],
)

# GAUGE - goes up and down. "How many requests are in flight right now?"
IN_PROGRESS = Gauge(
    "http_requests_in_progress",
    "Requests being handled at this instant.",
)

# INFO-style gauge - the value is always 1; the labels carry the news.
# This is how you see a blue-green deployment happen on a graph.
APP_INFO = Gauge(
    "app_info",
    "Always 1. The labels say which version and colour is running.",
    ["version", "color", "environment"],
)


# =============================================================================
# 3. TRACES (the beginner version)
#
# A trace is just an id that travels with a request. We give every request an
# id, put it in every log line it produces, and return it in a response header.
# If this app called another service, it would pass the same id along - and
# that is literally what distributed tracing is. Tools like OpenTelemetry add
# timing and parent/child spans on top of this one idea.
# =============================================================================


async def observe(request: Request, call_next):
    """Runs around every single request: times it, counts it, logs it."""
    # Reuse the caller's id if there is one, otherwise start a new trace.
    request_id = request.headers.get("x-request-id") or uuid.uuid4().hex[:12]
    request.state.request_id = request_id

    start = time.perf_counter()
    IN_PROGRESS.inc()
    try:
        response = await call_next(request)
    finally:
        IN_PROGRESS.dec()

    seconds = time.perf_counter() - start

    # Use the ROUTE ("/api/info"), never the raw URL. If we labelled metrics
    # with real URLs, every ?id=123 would create a new time series and
    # Prometheus would fall over. This is called cardinality, and it is the
    # one mistake everybody makes once.
    route = request.scope.get("route")
    path = getattr(route, "path", "unmatched")

    if path != "/metrics":  # do not measure Prometheus scraping us
        REQUESTS.labels(request.method, path, response.status_code).inc()
        LATENCY.labels(request.method, path).observe(seconds)

    log.info(
        f"{request.method} {request.url.path} -> {response.status_code}",
        extra={
            "fields": {
                "request_id": request_id,
                "method": request.method,
                "path": path,
                "status": response.status_code,
                "duration_ms": round(seconds * 1000, 1),
            }
        },
    )

    response.headers["X-Request-ID"] = request_id
    return response


def metrics_endpoint():
    """Prometheus reads this page every few seconds. Open it - it is just text."""
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


def setup_observability(app, version, color, environment):
    """One call in main.py switches on all three of the above."""
    _setup_logging()
    APP_INFO.labels(version=version, color=color, environment=environment).set(1)
    app.middleware("http")(observe)
    app.add_api_route("/metrics", metrics_endpoint, include_in_schema=False)
    log.info(
        "application started",
        extra={"fields": {"version": version, "color": color, "environment": environment}},
    )
