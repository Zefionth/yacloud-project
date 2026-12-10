"""Cloud Function: рендер PDF со списком покупок.

Вызывается приложением (sa-app) по HTTP с IAM-токеном.
Тело запроса: {"week": "2026-W50", "items": [{"name": "...", "qty": 1.5, "unit": "кг"}], "menu": {...}}
Ответ: {"url": "/files/<key>.pdf"}
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "_vendor"))

import json
import uuid
from datetime import datetime, timezone

import boto3
from fpdf import FPDF

FONT_PATH = os.path.join(os.path.dirname(__file__), "fonts", "DejaVuSans.ttf")
BUCKET = os.environ["REPORTS_BUCKET"]
PUBLIC_BASE = os.environ.get(
    "PUBLIC_BASE", f"https://storage.yandexcloud.net/{os.environ['REPORTS_BUCKET']}"
)


def _s3():
    return boto3.client(
        "s3",
        endpoint_url=os.environ.get("S3_ENDPOINT", "https://storage.yandexcloud.net"),
        aws_access_key_id=os.environ["S3_ACCESS_KEY"],
        aws_secret_access_key=os.environ["S3_SECRET_KEY"],
        region_name="ru-central1",
    )


def _build_pdf(week: str, items: list[dict], menu: list[dict] | None) -> bytes:
    pdf = FPDF(format="A4", unit="mm")
    pdf.add_font("DejaVu", "", FONT_PATH)
    pdf.set_auto_page_break(auto=True, margin=15)
    pdf.add_page()

    pdf.set_font("DejaVu", "", 20)
    pdf.cell(0, 12, f"Список покупок — {week}", new_x="LMARGIN", new_y="NEXT")

    pdf.set_font("DejaVu", "", 10)
    pdf.set_text_color(110, 110, 110)
    pdf.cell(0, 6, f"Сформировано {datetime.now(timezone.utc).astimezone().strftime('%d.%m.%Y %H:%M')}",
             new_x="LMARGIN", new_y="NEXT")
    pdf.set_text_color(0, 0, 0)
    pdf.ln(4)

    pdf.set_font("DejaVu", "", 13)
    pdf.cell(0, 8, "Купить:", new_x="LMARGIN", new_y="NEXT")
    pdf.ln(1)

    pdf.set_font("DejaVu", "", 11)
    for item in items:
        qty = item.get("qty")
        unit = item.get("unit") or ""
        qty_text = f"{qty:g} " if isinstance(qty, (int, float)) else ""
        pdf.multi_cell(0, 7, f"•  {item.get('name', '—')} — {qty_text}{unit}".rstrip(),
                       new_x="LMARGIN", new_y="NEXT")

    if menu:
        pdf.ln(6)
        pdf.set_font("DejaVu", "", 13)
        pdf.cell(0, 8, "План на неделю:", new_x="LMARGIN", new_y="NEXT")
        pdf.set_font("DejaVu", "", 10)
        for day in menu:
            dishes = ", ".join(day.get("dishes") or []) or "—"
            pdf.multi_cell(0, 6, f"{day.get('day', '')}: {dishes}", new_x="LMARGIN", new_y="NEXT")

    pdf.ln(8)
    pdf.set_font("DejaVu", "", 9)
    pdf.set_text_color(130, 130, 130)
    pdf.multi_cell(0, 5, "Ссылка действует ограниченное время — файл удаляется автоматически.",
                   new_x="LMARGIN", new_y="NEXT")

    return bytes(pdf.output())


def handler(event, context):
    body = event.get("body") or "{}"
    if event.get("isBase64Encoded"):
        import base64

        body = base64.b64decode(body).decode("utf-8")
    payload = json.loads(body) if isinstance(body, str) else body

    items = payload.get("items") or []
    if not items:
        return {"statusCode": 400, "body": json.dumps({"error": "items is empty"})}

    pdf_bytes = _build_pdf(payload.get("week") or "меню", items, payload.get("menu"))

    key = f"menu-{uuid.uuid4().hex}.pdf"
    _s3().put_object(
        Bucket=BUCKET,
        Key=key,
        Body=pdf_bytes,
        ContentType="application/pdf",
        CacheControl="private, max-age=3600",
    )

    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({"url": f"{PUBLIC_BASE}/{key}", "key": key}),
    }
