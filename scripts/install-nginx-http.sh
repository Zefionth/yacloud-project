#!/usr/bin/env bash
# Бутстрап nginx на ВМ: только :80 (ACME + прокси в приложение).
# Запускается один раз на КАЖДОЙ ВМ перед переключением NLB на target_port 80.
set -euo pipefail

sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx certbot
sudo mkdir -p /var/www/acme

sudo install -m 0644 deploy/nginx/urfu-http.conf /etc/nginx/sites-available/urfu
sudo ln -sf /etc/nginx/sites-available/urfu /etc/nginx/sites-enabled/urfu
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl reload nginx
curl -sf -m 5 localhost:80/api/health >/dev/null && echo "nginx http ok"
