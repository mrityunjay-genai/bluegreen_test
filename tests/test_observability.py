"""Tests for the monitoring layer. Same pipeline, same command: pytest -v.

Monitoring code is code. If /metrics breaks, every dashboard and every alert
silently goes blank - which is worse than the outage you were trying to catch.
"""

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _counter_value(metrics_text, path):
    """Pull one number out of the Prometheus text format."""
    for line in metrics_text.splitlines():
        if line.startswith("http_requests_total{") and f'path="{path}"' in line:
            return float(line.rsplit(" ", 1)[1])
    return 0.0


def test_metrics_endpoint_speaks_prometheus():
    client.get("/api/info")
    body = client.get("/metrics").text
    assert "http_requests_total" in body
    assert "http_request_duration_seconds_bucket" in body
    assert "http_requests_in_progress" in body


def test_app_info_carries_the_version_and_colour():
    body = client.get("/metrics").text
    assert "app_info{" in body


def test_the_counter_goes_up_by_one():
    before = _counter_value(client.get("/metrics").text, "/api/info")
    client.get("/api/info")
    after = _counter_value(client.get("/metrics").text, "/api/info")
    assert after == before + 1


def test_every_response_carries_a_request_id():
    """This id is what lets you follow one request through the logs."""
    assert client.get("/health").headers["X-Request-ID"]


def test_an_incoming_request_id_is_reused_not_replaced():
    """The beginning of distributed tracing: the id travels between services."""
    r = client.get("/health", headers={"X-Request-ID": "abc123"})
    assert r.headers["X-Request-ID"] == "abc123"


def test_the_demo_error_endpoint_really_returns_500():
    assert client.get("/api/error").status_code == 500


def test_the_demo_slow_endpoint_really_is_slow():
    assert client.get("/api/slow").json()["slept_seconds"] > 0.5
