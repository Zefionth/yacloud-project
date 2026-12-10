#!/usr/bin/env bash
# Выпускает сертификат Let's Encrypt на публичное имя sslip.io для IP балансировщика
# и включает TLS на всех ВМ. Идемпотентно: сертификат переиспользуется, если он есть.
#
#   bash scripts/setup-https.sh
#
# Что делает:
#   1. доставляет nginx на каждую ВМ (только :80 — ACME + прокси в приложение);
#   2. на первой ВМ выпускает сертификат для <ip-через-дефисы>.sslip.io
#      (на время выпуска остальные ВМ временно выводятся из target group,
#       чтобы ACME-запрос гарантированно попал на нужную ВМ);
#   3. раскладывает сертификат и TLS-конфиг на все ВМ и перезагружает nginx.
set -euo pipefail
cd "$(dirname "$0")/.."

export PATH="$PATH:$HOME/.local/bin:$HOME/bin"
SSH_KEY="${SSH_KEY:-secrets/ssh_key}"
APP_USER="${APP_USER:-ubuntu}"
YC="${YC:-yc}"

APP_URL=$(terraform output -raw app_url)
DOMAIN="${DOMAIN:-$(printf '%s' "$APP_URL" | sed -E 's#^https?://##; s#/$##')}"
TG_ID=$(terraform output -raw target_group_id)
SUBNET_A=$(terraform output -raw subnet_a_id)
SUBNET_B=$(terraform output -raw subnet_b_id)

mapfile -t NODES < <(terraform output -json app_nodes | python -c '
import json, sys
d = json.load(sys.stdin)
for key in sorted(d):
    n = d[key]
    print(n["external"], n["internal"], key)
')

[ "${#NODES[@]}" -ge 1 ] || { echo "нет ВМ в app_nodes — сначала make apply" >&2; exit 1; }

ssh_node() { # ip команда...
  local ip=$1; shift
  ssh -i "$SSH_KEY" -o StrictHostKeyChecking=no -o ConnectTimeout=10 "$APP_USER@$ip" "$@"
}

echo "→ домен: $DOMAIN"

# 1. nginx (:80) на всех ВМ
for node in "${NODES[@]}"; do
  read -r ip _internal _key <<<"$node"
  echo "→ nginx: $ip"
  if ! ssh_node "$ip" "test -f /etc/nginx/sites-available/urfu" 2>/dev/null; then
    tar czf - deploy scripts/install-nginx-http.sh | ssh_node "$ip" "mkdir -p /tmp/urfu-boot && tar xzf - -C /tmp/urfu-boot"
    ssh_node "$ip" "cd /tmp/urfu-boot && sudo bash scripts/install-nginx-http.sh"
  else
    ssh_node "$ip" "sudo systemctl is-active nginx >/dev/null || sudo systemctl start nginx"
  fi
done

# 2. сертификат на первой ВМ
read -r FIRST_IP _ _ <<<"${NODES[0]}"
CERT="/etc/letsencrypt/live/$DOMAIN/fullchain.pem"
# FORCE_RENEW=1 — принудительно перевыпустить (за 30 дней certbot renew не нужен:
# таймер на ВМ отключён, чтобы ACME-запросы не уходили на "чужую" ВМ).
if [ "${FORCE_RENEW:-0}" = "1" ] || ! ssh_node "$FIRST_IP" "sudo test -f $CERT" 2>/dev/null; then
  echo "→ выпускаю сертификат через $FIRST_IP"
  # остальные ВМ временно вне target group
  for node in "${NODES[@]:1}"; do
    read -r _ internal key <<<"$node"
    subnet=$SUBNET_A; [ "$key" = "b" ] && subnet=$SUBNET_B
    "$YC" load-balancer target-group remove-targets "$TG_ID" \
      --target "subnet-id=$subnet,address=$internal" >/dev/null
    echo "   $internal выведена из target group"
  done
  ssh_node "$FIRST_IP" "sudo certbot certonly --webroot -w /var/www/acme -d $DOMAIN \
      ${FORCE_RENEW:+--force-renewal} \
      --non-interactive --agree-tos --register-unsafely-without-email 2>&1 | tail -3"
  for node in "${NODES[@]:1}"; do
    read -r _ internal key <<<"$node"
    subnet=$SUBNET_A; [ "$key" = "b" ] && subnet=$SUBNET_B
    "$YC" load-balancer target-group add-targets "$TG_ID" \
      --target "subnet-id=$subnet,address=$internal" >/dev/null
    echo "   $internal возвращена в target group"
  done
else
  echo "→ сертификат уже есть на $FIRST_IP (переиспользую)"
fi

# 3. TLS-конфиг + сертификат на все ВМ
sed "s/__DOMAIN__/$DOMAIN/" deploy/nginx/urfu-tls.conf > .tmp/urfu-tls.conf
for node in "${NODES[@]}"; do
  read -r ip _internal _key <<<"$node"
  echo "→ TLS: $ip"
  if [ "$ip" != "$FIRST_IP" ]; then
    ssh_node "$FIRST_IP" "sudo tar czf - -C / etc/letsencrypt" | ssh_node "$ip" "sudo tar xzf - -C /"
  fi
  ssh_node "$ip" "cat > /tmp/urfu-tls.conf" <.tmp/urfu-tls.conf
  ssh_node "$ip" "sudo install -m 0644 /tmp/urfu-tls.conf /etc/nginx/sites-available/urfu \
    && sudo nginx -t && sudo systemctl reload nginx"
done

sleep 5
code=$(curl -s -o /dev/null -w '%{http_code}' -m 15 "https://$DOMAIN/api/health")
echo "HTTPS $DOMAIN → $code"
[ "$code" = "200" ] || { echo "HTTPS не поднялся" >&2; exit 1; }
