#!/usr/bin/env bash
# Публикация новой версии Cloud Function из бакета urfu-code.
#
# Почему не только terraform apply: провайдер yandex-cloud обновляет метаданные
# функции (labels, environment), но не создаёт новую версию при изменении пакета.
# Поэтому версия создаётся явно, с теми же параметрами, что описаны в function.tf.
set -euo pipefail
cd "$(dirname "$0")/.."

FUNCTION_ID="${FUNCTION_ID:-$(terraform output -raw function_id)}"
ZIP="${ZIP:-build/pdf-function.zip}"

[ -f "$ZIP" ] || { echo "нет $ZIP — сначала make build"; exit 1; }

SHA="$(sha256sum "$ZIP" | cut -d' ' -f1)"

# environment и service account берём у действующей версии, чтобы не дублировать секреты в скрипте.
CURRENT="$(yc serverless function version get-by-tag --function-id "$FUNCTION_ID" --tag '$latest' --format json)"
SA_ID="$(echo "$CURRENT" | python -c 'import json,sys; print(json.load(sys.stdin)["service_account_id"])')"
ENV="$(echo "$CURRENT" | python -c 'import json,sys; d=json.load(sys.stdin); print(",".join("%s=%s" % (k, v) for k, v in d.get("environment", {}).items()))')"

echo "== версия функции $FUNCTION_ID, sha256=$SHA"
yc serverless function version create \
  --function-id "$FUNCTION_ID" \
  --runtime python312 \
  --entrypoint index.handler \
  --memory 512m \
  --execution-timeout 60s \
  --service-account-id "$SA_ID" \
  --package-bucket-name urfu-code \
  --package-object-name functions/pdf.zip \
  --package-sha256 "$SHA" \
  --environment "$ENV"

echo "== готово"
