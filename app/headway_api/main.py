import os
import time
from dataclasses import asdict

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest
from pydantic import AwareDatetime, BaseModel, Field

from headway_api.headway import regularity

VERSION = os.getenv("APP_VERSION", "dev")
ENVIRONMENT = os.getenv("APP_ENVIRONMENT", "local")

REQUESTS = Counter("http_requests_total", "HTTP requests", ["method", "route", "status"])
LATENCY = Histogram("http_request_duration_seconds", "HTTP request duration", ["route"],
                    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5))
Gauge("app_info", "Running version", ["version", "environment"]).labels(VERSION, ENVIRONMENT).set(1)

app = FastAPI(title="Headway API", version=VERSION,
              description="Measures how regular a transit line is from its passage times.")


@app.middleware("http")
async def record_metrics(request: Request, call_next):
    start = time.perf_counter()
    status = 500  # kept if the handler raises
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        # The route template, never the raw path: raw paths would create
        # an unlimited number of time series.
        route = getattr(request.scope.get("route"), "path", "unmatched")
        if route not in ("/metrics", "/healthz"):
            REQUESTS.labels(request.method, route, status).inc()
            LATENCY.labels(route).observe(time.perf_counter() - start)


class HeadwayRequest(BaseModel):
    line: str = Field(min_length=1, max_length=50, examples=["Metro 4"])
    passages: list[AwareDatetime] = Field(
        min_length=2, max_length=2000,
        examples=[["2026-12-01T08:00:00Z", "2026-12-01T08:05:00Z", "2026-12-01T08:10:00Z", "2026-12-01T08:25:00Z"]])


class HeadwayResponse(BaseModel):
    line: str
    trains: int
    average_seconds: int
    median_seconds: int
    p90_seconds: int
    longest_seconds: int
    irregular_gaps: int
    irregular_percent: float


@app.post("/v1/headways")
def headways(body: HeadwayRequest) -> HeadwayResponse:
    try:
        return HeadwayResponse(line=body.line, **asdict(regularity(body.passages)))
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e)) from e


@app.get("/")
def info() -> dict:
    return {"service": "headway-api", "version": VERSION, "environment": ENVIRONMENT, "docs": "/docs"}


@app.get("/healthz", include_in_schema=False)
def healthz() -> dict:
    return {"status": "ok"}


@app.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
