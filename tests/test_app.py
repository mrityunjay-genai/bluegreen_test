"""Tests that run in every branch's pipeline before anything is deployed."""

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_returns_200():
    """CodeDeploy rolls back if this endpoint stops answering, so guard it."""
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json()["status"] == "healthy"


def test_info_has_the_fields_the_page_needs():
    r = client.get("/api/info")
    assert r.status_code == 200
    body = r.json()
    for field in ("version", "color", "environment", "hostname"):
        assert field in body


def test_home_page_renders():
    r = client.get("/")
    assert r.status_code == 200
    assert "Blue-Green Deployment Demo" in r.text


def test_colour_is_blue_or_green():
    colour = client.get("/api/info").json()["color"]
    assert colour in ("blue", "green")
