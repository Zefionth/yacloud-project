#!/usr/bin/env bash
# Создание сервисных аккаунтов проекта.
# Запускать в оболочке, где вы уже авторизованы как владелец каталога:
#   yc init        (или Cloud Shell)
#   export FOLDER_ID=<id каталога>
#   bash bootstrap/00-service-accounts.sh
#
# Скрипт идемпотентен: существующие SA/роли не пересоздаются.
set -euo pipefail

: "${FOLDER_ID:?export FOLDER_ID=<id каталога>}"
SECRETS_DIR="${SECRETS_DIR:-secrets}"
mkdir -p "$SECRETS_DIR"
chmod 700 "$SECRETS_DIR" 2>/dev/null || true

say() { printf '\n== %s\n' "$*" >&2; }

sa_id() { # имя -> id (пусто, если нет)
  yc iam service-account get --name "$1" --folder-id "$FOLDER_ID" --format json 2>/dev/null \
    | sed -n 's/.*"id": "\([^"]*\)".*/\1/p' | head -1
}

ensure_sa() { # имя, описание -> печатает id
  local name="$1" desc="$2" id
  id="$(sa_id "$name")"
  if [ -z "$id" ]; then
    yc iam service-account create --name "$name" --description "$desc" --folder-id "$FOLDER_ID" >/dev/null
    id="$(sa_id "$name")"
    say "создан $name ($id)"
  else
    say "уже есть $name ($id)"
  fi
  printf '%s' "$id"
}

grant() { # sa-id, role
  yc resource-manager folder add-access-binding "$FOLDER_ID" \
    --role "$1" --service-account-id "$2" --quiet 2>/dev/null \
    || yc resource-manager folder add-access-binding "$FOLDER_ID" \
         --role "$1" --service-account-id "$2"
}

key() { # sa-id, out-file
  if [ -f "$2" ]; then say "ключ уже есть: $2"; return; fi
  yc iam key create --service-account-id "$1" --output "$2" --description "$(basename "$2")" >/dev/null
  chmod 600 "$2" 2>/dev/null || true
  say "создан ключ $2"
}

# ---------------------------------------------------------------- 1. агент (я)
SA_AGENT="$(ensure_sa sa-agent "DSH agent: инфраструктура, деплой, диагностика")"
grant admin "$SA_AGENT"           # dev-каталог; сузить после сдачи см. docs/service-accounts.md
key   "$SA_AGENT" "$SECRETS_DIR/sa-agent.key.json"

# ------------------------------------------------------------ 2. terraform
SA_TF="$(ensure_sa sa-terraform "Terraform: развёртывание инфраструктуры")"
for r in editor iam.serviceAccounts.user vpc.publicAdmin; do grant "$r" "$SA_TF"; done
key "$SA_TF" "$SECRETS_DIR/sa-terraform.key.json"

# --------------------------------------------------------- 3. приложение (ВМ)
SA_APP="$(ensure_sa sa-app "VM приложения: Object Storage, YDB, Monium, вызов функции")"
for r in storage.editor ydb.editor monium.metrics.writer functions.functionInvoker; do grant "$r" "$SA_APP"; done

# ------------------------------------------------- 4. cloud function (рендер)
SA_FN="$(ensure_sa sa-fn "Cloud Function: рендер картинок в Object Storage")"
for r in storage.editor ydb.editor monium.metrics.writer; do grant "$r" "$SA_FN"; done

# --------------------------------------------- 5. бакет под terraform state
BUCKET="${TFSTATE_BUCKET:-urfu-tfstate-$(yc config get cloud-id 2>/dev/null | tr -d '\n' | tail -c 7)}"
if ! yc storage bucket get --name "$BUCKET" >/dev/null 2>&1; then
  yc storage bucket create --name "$BUCKET" --default-storage-class standard --max-size 1073741824 >/dev/null
  yc storage bucket update --name "$BUCKET" --versioning versioning-enabled >/dev/null
  say "создан бакет state: $BUCKET"
else
  say "бакет state уже есть: $BUCKET"
fi

if [ ! -f "$SECRETS_DIR/tfstate.key.txt" ]; then
  yc iam access-key create --service-account-id "$SA_TF" --description tfstate > "$SECRETS_DIR/tfstate.key.txt"
  chmod 600 "$SECRETS_DIR/tfstate.key.txt" 2>/dev/null || true
  say "создан S3-ключ для state: $SECRETS_DIR/tfstate.key.txt"
fi

cat <<EOF

Готово. Передайте агенту:
  FOLDER_ID=$FOLDER_ID
  BUCKET=$BUCKET
  ключ агента:        $SECRETS_DIR/sa-agent.key.json
  ключ terraform:     $SECRETS_DIR/sa-terraform.key.json
  S3-ключ state:      $SECRETS_DIR/tfstate.key.txt

Проверка, что агент может работать:
  yc config set service-account-key $SECRETS_DIR/sa-agent.key.json
  yc config set folder-id $FOLDER_ID
  yc vpc network list
EOF
