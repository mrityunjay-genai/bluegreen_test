"""Blue-Green demo app.

The three endpoints the deployment needs:
  GET /          -> the web page you see in the browser
  GET /health    -> the ALB and CodeDeploy poll this. 200 = healthy.
  GET /api/info  -> the JSON the page refreshes itself from

Plus four for the monitoring class (see app/observability.py and MONITORING.md):
  GET /metrics   -> the numbers Prometheus scrapes
  GET /api/slow  -> takes ~1 second, so you can watch latency graphs react
  GET /api/error -> returns 500, so you can watch an alert fire
"""

import os
import random
import socket
import time
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import HTMLResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates

from app.observability import log, setup_observability

BASE_DIR = Path(__file__).resolve().parent

# These three come from the ECS task definition (Terraform sets them).
APP_VERSION = os.getenv("APP_VERSION", "1.0.0")
APP_COLOR = os.getenv("APP_COLOR", "blue")
ENVIRONMENT = os.getenv("ENVIRONMENT", "development")

app = FastAPI(title="Blue-Green Demo", version=APP_VERSION)
app.mount("/static", StaticFiles(directory=BASE_DIR / "static"), name="static")
templates = Jinja2Templates(directory=BASE_DIR / "templates")

# Structured logs + /metrics + a request id on every request. One line.
setup_observability(app, APP_VERSION, APP_COLOR, ENVIRONMENT)


@app.get("/health")
def health():
    """If this ever stops returning 200, CodeDeploy rolls the deployment back."""
    return {"status": "healthy", "version": APP_VERSION, "color": APP_COLOR}


@app.get("/api/info")
def info():
    return {
        "version": APP_VERSION,
        "color": APP_COLOR,
        "environment": ENVIRONMENT,
        "hostname": socket.gethostname(),
    }


@app.get("/api/slow")
def slow():
    """Deliberately slow, so the p95 latency panel and the SlowRequests alert move."""
    delay = random.uniform(0.6, 1.4)
    time.sleep(delay)
    return {"slept_seconds": round(delay, 2)}


@app.get("/api/error")
def error(request: Request):
    """Deliberately broken, so the error-rate panel and the HighErrorRate alert move."""
    log.error(
        "the demo error endpoint was called",
        extra={"fields": {"request_id": request.state.request_id}},
    )
    raise HTTPException(status_code=500, detail="This 500 is on purpose.")


@app.get("/", response_class=HTMLResponse)
def home(request: Request):
    return templates.TemplateResponse(
        request=request,
        name="index.html",
        context={
            "version": APP_VERSION,
            "color": APP_COLOR,
            "environment": ENVIRONMENT,
            "hostname": socket.gethostname(),
        },
    )
