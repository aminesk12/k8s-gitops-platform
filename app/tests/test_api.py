from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from headway_api.headway import regularity
from headway_api.main import app

client = TestClient(app)
T0 = datetime(2026, 12, 1, 8, tzinfo=timezone.utc)


def at(*minutes):
    return [(T0 + timedelta(minutes=m)).isoformat() for m in minutes]


def test_one_hole_in_a_regular_service():
    r = client.post("/v1/headways", json={"line": "Metro 4", "passages": at(0, 5, 10, 25, 30)})
    assert r.status_code == 200
    assert r.json() == {"line": "Metro 4", "trains": 5, "average_seconds": 450, "median_seconds": 300,
                        "p90_seconds": 720, "longest_seconds": 900, "irregular_gaps": 1, "irregular_percent": 25.0}


def test_order_and_duplicates_do_not_matter():
    clean = [T0 + timedelta(minutes=m) for m in (0, 5, 10)]
    assert regularity([clean[2], clean[0], clean[1], clean[0]]) == regularity(clean)


def test_two_trains_are_enough():
    assert regularity([T0, T0 + timedelta(minutes=4)]).p90_seconds == 240


@pytest.mark.parametrize("passages", [
    at(0),                                             # one train
    at(0, 0),                                          # the same train twice
    ["2026-12-01T08:00:00", "2026-12-01T08:05:00"],    # no time zone: ambiguous
    ["yesterday", "today"],
])
def test_unusable_input_is_rejected(passages):
    assert client.post("/v1/headways", json={"line": "X", "passages": passages}).status_code == 422


def test_metrics_use_route_templates_and_skip_probes():
    client.get("/healthz")
    client.get("/unknown/12345")
    text = client.get("/metrics").text
    assert 'http_requests_total{method="GET",route="unmatched",status="404"}' in text
    assert "12345" not in text
    assert "/healthz" not in text
