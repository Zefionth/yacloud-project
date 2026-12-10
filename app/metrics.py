"""Метрики приложения в Yandex Monium (Monitoring API v2).

Раз в минуту отправляем три агрегата за окно:
  urfu.api.requests     — число запросов,
  urfu.api.responses_5xx — число ответов 5xx,
  urfu.api.latency_ms   — средняя длительность запроса, мс.

Авторизация — IAM-токен из сервиса метаданных ВМ (роль sa-app
monium.metrics.writer уже выдана). Сеть до API — обычный HTTPS.
"""

import json
import os
import threading
import time
import urllib.request

API = (
    "https://monitoring.api.cloud.yandex.net/monitoring/v2/data/write"
    "?service=custom"
)
METADATA_URL = (
    "http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token"
)
FLUSH_SECONDS = int(os.getenv("METRICS_FLUSH_SECONDS", "60"))

_lock = threading.Lock()
_state = {"requests": 0, "errors": 0, "latency_sum_ms": 0.0, "latency_count": 0}
_started = False


def _token() -> str:
    request = urllib.request.Request(METADATA_URL, headers={"Metadata-Flavor": "Google"})
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.loads(response.read())["access_token"]


def observe(path: str, status_code: int, duration_ms: float) -> None:
    with _lock:
        _state["requests"] += 1
        if status_code >= 500:
            _state["errors"] += 1
        _state["latency_sum_ms"] += duration_ms
        _state["latency_count"] += 1


def _flush() -> None:
    with _lock:
        requests = _state["requests"]
        errors = _state["errors"]
        latency = (
            _state["latency_sum_ms"] / _state["latency_count"]
            if _state["latency_count"]
            else 0.0
        )
        _state.update(requests=0, errors=0, latency_sum_ms=0.0, latency_count=0)

    if requests == 0 and errors == 0:
        return

    folder_id = os.getenv("FOLDER_ID", "")
    if not folder_id:
        return

    body = {
        "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "metrics": [
            {"name": "urfu.api.requests", "value": requests, "labels": {}},
            {"name": "urfu.api.responses_5xx", "value": errors, "labels": {}},
            {"name": "urfu.api.latency_ms", "value": round(latency, 1), "labels": {}},
        ],
    }
    url = f"{API}&folderId={folder_id}"
    request = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json", "Authorization": f"Bearer {_token()}"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        response.read()


def _loop() -> None:
    while True:
        time.sleep(FLUSH_SECONDS)
        try:
            _flush()
        except Exception:  # noqa: BLE001 — метрики не должны ронять приложение
            pass


def start() -> None:
    """Запускает фоновый отправитель метрик (идемпотентно)."""
    global _started
    if _started or not os.getenv("FOLDER_ID"):
        return
    _started = True
    threading.Thread(target=_loop, name="metrics-flusher", daemon=True).start()


# --- Prometheus-экспозиция (для Grafana/Prometheus на ВМ) ---------------
# Те же события, что уходят в Monitoring API, отдаём в формате Prometheus
# по /metrics, чтобы их скрейпил Prometheus.

from prometheus_client import Counter, Gauge, Histogram  # noqa: E402

PROM_REQUESTS = Counter(
    "http_requests_total", "HTTP-запросы API", ["method", "route", "status"]
)
PROM_LATENCY = Histogram(
    "http_request_duration_seconds", "Длительность запроса, с", ["route"]
)
PROM_UP = Gauge("urfu_app_up", "1 — приложение отвечает")
PROM_UP.set(1)


def prom_observe(method: str, path: str, status_code: int, duration_ms: float) -> None:
    route = path if len(path) < 64 else path[:64]
    PROM_REQUESTS.labels(method=method or "GET", route=route, status=str(status_code)).inc()
    PROM_LATENCY.labels(route=route).observe(duration_ms / 1000.0)
