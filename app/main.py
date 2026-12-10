"""API «Кухня на неделю».

CRM-сценарий: рецепты с ингредиентами и шагами, сборка меню на неделю и
генерация PDF-списка покупок через Cloud Function.
"""

import os
import time
import uuid
from collections import defaultdict

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response
from fastapi.staticfiles import StaticFiles
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

import db
import metrics
import pdf_client
from models import MenuIn, PurchaseRequest, RecipeIn

APP_ENV = os.getenv("APP_ENV", "production")

app = FastAPI(title="Кухня на неделю", version="1.0.0")
metrics.start()


@app.middleware("http")
async def count_requests(request, call_next):
    started = time.perf_counter()
    try:
        response = await call_next(request)
    except Exception:
        elapsed = (time.perf_counter() - started) * 1000
        metrics.observe(request.url.path, 500, elapsed)
        metrics.prom_observe(request.method, request.url.path, 500, elapsed)
        raise
    elapsed = (time.perf_counter() - started) * 1000
    metrics.observe(request.url.path, response.status_code, elapsed)
    metrics.prom_observe(request.method, request.url.path, response.status_code, elapsed)
    return response


@app.get("/metrics")
def prometheus_metrics():
    """Экспозиция для Prometheus (Grafana на ВМ снимает графики отсюда)."""
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["*"],
)


@app.get("/api/health")
def health():
    return {"status": "ok", "service": "cookbook-api"}


@app.get("/api/recipes")
def list_recipes(q: str | None = None, tag: str | None = None):
    return db.list_recipes(search=q, tag=tag)


@app.get("/api/recipes/{recipe_id}")
def get_recipe(recipe_id: str):
    recipe = db.get_recipe(recipe_id)
    if recipe is None:
        raise HTTPException(status_code=404, detail="recipe not found")
    return recipe


@app.post("/api/recipes", status_code=201)
def create_recipe(data: RecipeIn):
    return db.create_recipe(data.model_dump())


@app.put("/api/recipes/{recipe_id}")
def update_recipe(recipe_id: str, data: RecipeIn):
    recipe = db.update_recipe(recipe_id, data.model_dump())
    if recipe is None:
        raise HTTPException(status_code=404, detail="recipe not found")
    return recipe


@app.delete("/api/recipes/{recipe_id}", status_code=204)
def delete_recipe(recipe_id: str):
    if not db.delete_recipe(recipe_id):
        raise HTTPException(status_code=404, detail="recipe not found")


@app.get("/api/menu/{week}")
def get_menu(week: str):
    return db.get_menu(week)


@app.put("/api/menu/{week}")
def save_menu(week: str, data: MenuIn):
    days = {key: day.model_dump() for key, day in data.days.items()}
    return db.save_menu(week, days)


def _collect_purchases(days: dict) -> tuple[list[dict], list[dict]]:
    recipe_ids: list[str] = []
    menu_plan: list[dict] = []
    for day_key, day in days.items():
        menu_plan.append({"day": day_key, "dishes": day.get("dishes") or []})
        recipe_ids.extend(day.get("recipe_ids") or [])

    recipes = db.recipes_by_ids(sorted(set(recipe_ids)))
    totals: dict[tuple[str, str], float | None] = defaultdict(lambda: None)
    for recipe in recipes:
        for ing in recipe.get("ingredients") or []:
            name = (ing.get("name") or "").strip()
            if not name:
                continue
            unit = (ing.get("unit") or "").strip()
            qty = ing.get("qty")
            key = (name.casefold(), unit)
            current = totals[key]
            totals[key] = (current or 0) + qty if qty is not None else current

    items = []
    seen_names: set[str] = set()
    for (name_key, unit), qty in totals.items():
        display_name = next(
            (ing["name"] for r in recipes for ing in (r.get("ingredients") or [])
             if (ing.get("name") or "").strip().casefold() == name_key),
            name_key,
        )
        items.append({"name": display_name, "qty": qty, "unit": unit or None})
        seen_names.add(name_key)
    items.sort(key=lambda item: item["name"].casefold())
    return items, menu_plan


@app.post("/api/menu/{week}/purchases", status_code=201)
def build_purchases(week: str, _data: PurchaseRequest | None = None):
    menu = db.get_menu(week)
    if not menu["days"]:
        raise HTTPException(status_code=400, detail="menu is empty")

    items, menu_plan = _collect_purchases(menu["days"])
    if not items:
        raise HTTPException(status_code=400, detail="no ingredients in menu recipes")

    try:
        result = pdf_client.invoke_pdf({"week": week, "items": items, "menu": menu_plan})
    except Exception as exc:  # noqa: BLE001 — отдаём 502 с понятным текстом
        raise HTTPException(status_code=502, detail=f"pdf render failed: {exc}") from exc

    report_id = str(uuid.uuid4())
    db.save_report(report_id, week, result["url"])
    return {"id": report_id, "week": week, "url": result["url"], "items": items}


# --- Уведомления Grafana ------------------------------------------------
# Grafana отправляет алерты вебхуком в приложение: так уведомления видны
# в самом сервисе (GET /api/alerts) и попадают в журнал, даже если почта
# или Telegram не настроены.

# Уведомления храним в YDB, чтобы история переживала перезапуск приложения.

@app.post("/api/alerts/hook", status_code=202)
async def grafana_alert_hook(request: Request):
    payload = await request.json()
    alerts = payload.get("alerts") or []
    for item in alerts:
        db.save_alert(
            {
                "status": item.get("status"),
                "name": item.get("labels", {}).get("alertname"),
                "summary": item.get("annotations", {}).get("summary"),
                "since": item.get("startsAt"),
            }
        )
    return {"received": len(alerts), "status": payload.get("status")}


@app.get("/api/alerts")
def recent_alerts():
    return {"alerts": db.list_alerts(50)}


# SPA отдаётся тем же процессом: один входной адрес (NLB → ВМ:8080).
FRONTEND_DIR = os.getenv(
    "FRONTEND_DIR", os.path.dirname(os.path.abspath(__file__))
)
if os.path.isdir(FRONTEND_DIR):
    app.mount("/", StaticFiles(directory=FRONTEND_DIR, html=True), name="frontend")
