#!/usr/bin/env bash
# Раскладывает app/ и frontend/ на обе ВМ приложения и перезапускает сервис.
# Не требует make: `bash scripts/deploy.sh` или `make deploy`.
set -euo pipefail

cd "$(dirname "$0")/.."

SSH_KEY="${SSH_KEY:-secrets/ssh_key}"
APP_USER="${APP_USER:-ubuntu}"
APP_DIR="${APP_DIR:-/opt/urfu}"

ips=$(terraform output -json app_nodes | python -c "import json,sys; d=json.load(sys.stdin); print(' '.join(v['external'] for v in d.values()))")
[ -n "$ips" ] || { echo "нет IP ВМ — сначала terraform apply" >&2; exit 1; }

for ip in $ips; do
  echo "→ $ip"
  tar czf - -C app . \
    | ssh -i "$SSH_KEY" -o StrictHostKeyChecking=no "$APP_USER@$ip" \
        "tar xzf - -C $APP_DIR --exclude=__pycache__ && rm -rf $APP_DIR/__pycache__"
  tar czf - -C frontend . \
    | ssh -i "$SSH_KEY" -o StrictHostKeyChecking=no "$APP_USER@$ip" \
        "tar xzf - -C $APP_DIR"
  ssh -i "$SSH_KEY" -o StrictHostKeyChecking=no "$APP_USER@$ip" \
    "sudo systemctl restart urfu-app && sleep 3 && systemctl is-active urfu-app && curl -sf localhost:8080/api/health && echo"
done
