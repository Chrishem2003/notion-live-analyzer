"""Compatibility contract for Starlette's current TestClient transport."""

import httpx2
from fastapi import FastAPI
from fastapi.testclient import TestClient


def test_fastapi_testclient_uses_httpx2_transport():
    app = FastAPI()

    @app.get("/health")
    def health():
        return {"status": "ok"}

    with TestClient(app) as client:
        response = client.get("/health")

    assert isinstance(response, httpx2.Response)
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
