"""Тонкий клиент Cloud Function для рендера PDF.

Вызывается по публичному адресу функции, авторизация — IAM-токен из сервиса
метаданных ВМ (роль sa-app содержит functions.functionInvoker).
"""

import json
import os
import urllib.request

FUNCTION_ID = os.environ.get("FUNCTION_ID", "")
IAM_TOKEN_FILE = os.environ.get("IAM_TOKEN_FILE")

METADATA_URL = (
    "http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token"
)


def _iam_token() -> str:
    if IAM_TOKEN_FILE and os.path.exists(IAM_TOKEN_FILE):
        with open(IAM_TOKEN_FILE, encoding="utf-8") as fh:
            return fh.read().strip()

    request = urllib.request.Request(METADATA_URL, headers={"Metadata-Flavor": "Google"})
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.loads(response.read())["access_token"]


def invoke_pdf(payload: dict) -> dict:
    if not FUNCTION_ID:
        raise RuntimeError("FUNCTION_ID is not configured")

    url = f"https://functions.yandexcloud.net/{FUNCTION_ID}"
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=body,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {_iam_token()}",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=90) as response:
        data = json.loads(response.read())
    if "url" not in data:
        raise RuntimeError(f"unexpected function response: {data}")
    return data
