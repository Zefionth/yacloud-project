#!/usr/bin/env bash
# Сборка zip-артефакта Cloud Function: код + зависимости + шрифт с кириллицей.
# Зависимости ставятся под linux x86_64 / python3.12 (runtime функции).
set -euo pipefail
cd "$(dirname "$0")/.."

PY="${PYTHON:-.venv/Scripts/python.exe}"
INDEX="${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
DIR=functions/pdf
FONT_URL="${FONT_URL:-https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_2_37/dejavu-fonts-ttf-2.37.zip}"

"$PY" - <<'PYEOF'
import os, shutil
for p in ("functions/pdf/_vendor", "functions/pdf/fonts", ".tmp/wheels"):
    if os.path.isdir(p):
        shutil.rmtree(p)
PYEOF
mkdir -p "$DIR/_vendor" "$DIR/fonts" .tmp/wheels

echo "== зависимости функции"
"$PY" -m pip download -q --no-cache-dir --index-url "$INDEX" --dest .tmp/wheels \
  --platform manylinux2014_x86_64 --implementation cp --python-version 3.12 --abi cp312 \
  --only-binary=:all: -r "$DIR/requirements.txt"

for w in .tmp/wheels/*.whl; do
  "$PY" -m zipfile -e "$w" "$DIR/_vendor" >/dev/null
done

echo "== чистка лишнего из _vendor"
"$PY" - "$DIR/_vendor" <<'PYEOF'
import glob, os, shutil, sys

vendor = sys.argv[1]

# Pillow нужен fpdf2 только для картинок, а мы рендерим текст.
for victim in ("PIL", "pillow.libs", "numpy", "numpy.libs"):
    path = os.path.join(vendor, victim)
    if os.path.isdir(path):
        shutil.rmtree(path)

# botocore несёт JSON-описания всех сервисов AWS (~20 МБ). Нужны только s3 и sts.
s3_dir = os.path.join(vendor, "botocore", "data")
if os.path.isdir(s3_dir):
    for name in os.listdir(s3_dir):
        if name not in {"s3", "sts", "_retry.json", "partitions.json"}:
            target = os.path.join(s3_dir, name)
            if os.path.isdir(target):
                shutil.rmtree(target)

for pattern in ("*.dist-info", "*.egg-info"):
    for path in glob.glob(os.path.join(vendor, pattern)):
        shutil.rmtree(path)
PYEOF

echo "== шрифт DejaVuSans"
curl -fsSL -o .tmp/dejavu.zip "$FONT_URL"
"$PY" - "$PWD/$DIR/fonts" <<'PYEOF'
import sys, zipfile, os
out = sys.argv[1]
with zipfile.ZipFile(".tmp/dejavu.zip") as z:
    names = [n for n in z.namelist() if n.endswith("/DejaVuSans.ttf")]
    if not names:
        sys.exit("DejaVuSans.ttf not found in archive")
    with z.open(names[0]) as src, open(os.path.join(out, "DejaVuSans.ttf"), "wb") as dst:
        dst.write(src.read())
print("font ok")
PYEOF

du -sh "$DIR/_vendor" "$DIR/fonts"
echo "готово: функции/pdf укомплектован"
