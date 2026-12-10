"""Слой доступа к YDB (serverless).

Соединение переиспользуется на всё время жизни процесса, запросы идут через
QuerySessionPool с ретраями. Таблицы создаются Terraform-ом (ydb.tf).
"""

import json
import os
import uuid
from datetime import datetime, timezone

import ydb

_raw_endpoint = os.environ["YDB_ENDPOINT"]
# YDB serverless доступен только по TLS; в env может прийти голый host:port.
ENDPOINT = _raw_endpoint if "://" in _raw_endpoint else f"grpcs://{_raw_endpoint}"
DATABASE = os.environ["YDB_DATABASE"]

_pool: ydb.QuerySessionPool | None = None


def _credentials():
    key_file = os.getenv("YDB_SA_KEY_FILE")
    if key_file:
        return ydb.iam.ServiceAccountCredentials.from_file(key_file)
    return ydb.iam.MetadataUrlCredentials()


def get_pool() -> ydb.QuerySessionPool:
    global _pool
    if _pool is None:
        driver = ydb.Driver(endpoint=ENDPOINT, database=DATABASE, credentials=_credentials())
        try:
            driver.wait(timeout=45)
        except TimeoutError as exc:  # серверлесс-YDB может «просыпаться» дольше
            raise RuntimeError(f"YDB driver init timeout: {driver.discovery_debug_details()}") from exc
        _pool = ydb.QuerySessionPool(driver)
        _pool.execute_with_retries("SELECT 1;")  # проверка, что база отвечает
    return _pool


def _json_param(value) -> ydb.TypedValue:
    return ydb.TypedValue(json.dumps(value, ensure_ascii=False), ydb.PrimitiveType.Json)


def _payload(value):
    if isinstance(value, (bytes, bytearray)):
        value = value.decode("utf-8")
    if isinstance(value, str):
        return json.loads(value)
    return value


def _now_naive_utc() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _ts_param(value: datetime) -> ydb.TypedValue:
    """SDK 3.x не выводит тип datetime сам — передаём Timestamp явно (мкс)."""
    epoch_us = int(value.replace(tzinfo=timezone.utc).timestamp() * 1_000_000)
    return ydb.TypedValue(epoch_us, ydb.PrimitiveType.Timestamp)


def _row_to_recipe(row) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "created_at": row["created_at"],
        **(_payload(row["payload"]) or {}),
    }


def list_recipes(search: str | None = None, tag: str | None = None) -> list[dict]:
    query = "SELECT id, title, payload, created_at FROM recipes ORDER BY created_at DESC LIMIT 500;"
    result_sets = get_pool().execute_with_retries(query)
    recipes = [_row_to_recipe(row) for row in result_sets[0].rows]

    if search:
        needle = search.casefold()
        recipes = [
            r
            for r in recipes
            if needle in r["title"].casefold()
            or needle in (r.get("description") or "").casefold()
            or any(needle in t.casefold() for t in r.get("tags") or [])
        ]
    if tag:
        recipes = [r for r in recipes if tag in (r.get("tags") or [])]
    return recipes


def get_recipe(recipe_id: str) -> dict | None:
    query = """
        SELECT id, title, payload, created_at
        FROM recipes WHERE id = $id;
    """
    params = {"$id": recipe_id}
    result_sets = get_pool().execute_with_retries(query, params)
    rows = result_sets[0].rows
    return _row_to_recipe(rows[0]) if rows else None


def create_recipe(data: dict) -> dict:
    recipe_id = str(uuid.uuid4())
    created_at = _now_naive_utc()
    payload = {k: v for k, v in data.items() if k not in {"id", "created_at"}}

    query = """
        DECLARE $id AS Utf8;
        DECLARE $title AS Utf8;
        DECLARE $payload AS Json;
        DECLARE $created_at AS Timestamp;
        UPSERT INTO recipes (id, title, payload, created_at)
        VALUES ($id, $title, $payload, $created_at);
    """
    params = {
        "$id": recipe_id,
        "$title": data["title"],
        "$payload": _json_param(payload),
        "$created_at": _ts_param(created_at),
    }
    get_pool().execute_with_retries(query, params)
    return {"id": recipe_id, "created_at": created_at, **payload}


def update_recipe(recipe_id: str, data: dict) -> dict | None:
    if get_recipe(recipe_id) is None:
        return None

    payload = {k: v for k, v in data.items() if k not in {"id", "created_at"}}
    query = """
        DECLARE $id AS Utf8;
        DECLARE $title AS Utf8;
        DECLARE $payload AS Json;
        UPDATE recipes SET title = $title, payload = $payload WHERE id = $id;
    """
    params = {
        "$id": recipe_id,
        "$title": data["title"],
        "$payload": _json_param(payload),
    }
    get_pool().execute_with_retries(query, params)
    return {"id": recipe_id, **payload}


def delete_recipe(recipe_id: str) -> bool:
    if get_recipe(recipe_id) is None:
        return False
    query = "DECLARE $id AS Utf8; DELETE FROM recipes WHERE id = $id;"
    get_pool().execute_with_retries(query, {"$id": recipe_id})
    return True


def get_menu(week: str) -> dict:
    query = "SELECT week, payload, updated_at FROM menus WHERE week = $week;"
    result_sets = get_pool().execute_with_retries(query, {"$week": week})
    rows = result_sets[0].rows
    if not rows:
        return {"week": week, "days": {}, "updated_at": None}
    row = rows[0]
    return {"week": row["week"], "days": _payload(row["payload"]) or {}, "updated_at": row["updated_at"]}


def save_menu(week: str, days: dict) -> dict:
    updated_at = _now_naive_utc()
    query = """
        DECLARE $week AS Utf8;
        DECLARE $payload AS Json;
        DECLARE $updated_at AS Timestamp;
        UPSERT INTO menus (week, payload, updated_at)
        VALUES ($week, $payload, $updated_at);
    """
    params = {
        "$week": week,
        "$payload": _json_param(days),
        "$updated_at": _ts_param(updated_at),
    }
    get_pool().execute_with_retries(query, params)
    return {"week": week, "days": days, "updated_at": updated_at}


def recipes_by_ids(ids: list[str]) -> list[dict]:
    if not ids:
        return []
    query = """
        DECLARE $ids AS List<Utf8>;
        SELECT id, title, payload, created_at FROM recipes WHERE id IN $ids;
    """
    result_sets = get_pool().execute_with_retries(query, {"$ids": ids})
    return [_row_to_recipe(row) for row in result_sets[0].rows]


def save_report(report_id: str, week: str, url: str) -> None:
    query = """
        DECLARE $id AS Utf8;
        DECLARE $week AS Utf8;
        DECLARE $url AS Utf8;
        DECLARE $created_at AS Timestamp;
        UPSERT INTO reports (id, week, url, created_at)
        VALUES ($id, $week, $url, $created_at);
    """
    params = {
        "$id": report_id,
        "$week": week,
        "$url": url,
        "$created_at": _ts_param(_now_naive_utc()),
    }
    get_pool().execute_with_retries(query, params)


def save_alert(alert: dict) -> None:
    alert_id = str(uuid.uuid4())
    query = """
        DECLARE $id AS Utf8;
        DECLARE $name AS Utf8;
        DECLARE $status AS Utf8;
        DECLARE $summary AS Utf8;
        DECLARE $created_at AS Timestamp;
        UPSERT INTO alerts (id, name, status, summary, created_at)
        VALUES ($id, $name, $status, $summary, $created_at);
    """
    params = {
        "$id": alert_id,
        "$name": str(alert.get("name") or ""),
        "$status": str(alert.get("status") or ""),
        "$summary": str(alert.get("summary") or ""),
        "$created_at": _ts_param(_now_naive_utc()),
    }
    get_pool().execute_with_retries(query, params)


def list_alerts(limit: int = 50) -> list[dict]:
    query = f"""
        SELECT id, name, status, summary, created_at
        FROM alerts ORDER BY created_at DESC LIMIT {int(limit)};
    """
    result_sets = get_pool().execute_with_retries(query)
    return [
        {
            "id": row["id"],
            "name": row["name"],
            "status": row["status"],
            "summary": row["summary"],
            "updated": row["created_at"].strftime("%Y-%m-%dT%H:%M:%S") if row["created_at"] else "",
        }
        for row in result_sets[0].rows
    ]
