#!/usr/bin/env bash
# Устанавливает Prometheus + node_exporter + Grafana на ВМ приложения
# и раскладывает provisioning (дашборд, алерты, каналы уведомлений).
#
# Запуск на ВМ из каталога /tmp/urfu-monitoring:
#   sudo GRAFANA_ADMIN_PASSWORD=<пароль> bash install-monitoring.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Из репозитория: <repo>/scripts/install-monitoring.sh → <repo>/monitoring.
# Из бандла: /tmp/urfu-monitoring/install-monitoring.sh → /tmp/urfu-monitoring/monitoring.
if [[ -d "$HERE/monitoring" ]]; then
  SRC="$HERE/monitoring"
elif [[ -d "$HERE/../monitoring" ]]; then
  SRC="$(cd "$HERE/.." && pwd)/monitoring"
else
  echo "не найден каталог monitoring рядом со скриптом" >&2
  exit 1
fi
export DEBIAN_FRONTEND=noninteractive

echo "==> apt: prometheus, node_exporter"
apt-get update -qq
apt-get install -y -qq prometheus prometheus-node-exporter ca-certificates curl

echo "==> Grafana OSS"
if ! command -v grafana-server >/dev/null; then
  GRAFANA_VERSION="${GRAFANA_VERSION:-11.3.0}"
  curl -fsSL -A "Mozilla/5.0 (X11; Linux x86_64)" \
    -o /tmp/grafana.deb \
    "https://dl.grafana.com/oss/release/grafana_${GRAFANA_VERSION}_amd64.deb"
  dpkg -i /tmp/grafana.deb || apt-get install -f -y -qq
fi

echo "==> Prometheus config"
install -m 644 "$SRC/prometheus.yml" /etc/prometheus/prometheus.yml

echo "==> Grafana provisioning"
install -d /etc/grafana/provisioning/datasources \
           /etc/grafana/provisioning/dashboards \
           /etc/grafana/provisioning/alerting \
           /var/lib/grafana/dashboards
install -m 644 "$SRC/grafana/datasource.yml" /etc/grafana/provisioning/datasources/prometheus.yml
install -m 644 "$SRC/grafana/dashboards.yml" /etc/grafana/provisioning/dashboards/urfu.yml
install -m 644 "$SRC/grafana/dashboards/urfu-api.json" /var/lib/grafana/dashboards/urfu-api.json
install -m 640 "$SRC/grafana/alerting/contact-points.yml" /etc/grafana/provisioning/alerting/contact-points.yml
install -m 640 "$SRC/grafana/alerting/policies.yml" /etc/grafana/provisioning/alerting/policies.yml
install -m 640 "$SRC/grafana/alerting/rules.yml" /etc/grafana/provisioning/alerting/rules.yml
chown -R grafana:grafana /var/lib/grafana/dashboards /etc/grafana/provisioning

echo "==> Services"
systemctl enable prometheus prometheus-node-exporter grafana-server >/dev/null 2>&1
systemctl restart prometheus prometheus-node-exporter grafana-server

echo "==> Grafana admin password"
if [[ -z "${GRAFANA_ADMIN_PASSWORD:-}" && -f "$(dirname "$0")/grafana-admin.txt" ]]; then
  GRAFANA_ADMIN_PASSWORD="$(cat "$(dirname "$0")/grafana-admin.txt")"
fi
if [[ -n "${GRAFANA_ADMIN_PASSWORD:-}" ]]; then
  install -d /etc/systemd/system/grafana-server.service.d
  cat > /etc/systemd/system/grafana-server.service.d/override.conf <<EOF
[Service]
Environment=GF_SECURITY_ADMIN_PASSWORD=$GRAFANA_ADMIN_PASSWORD
EOF
  systemctl daemon-reload
  systemctl restart grafana-server
fi

sleep 8
if command -v grafana-cli >/dev/null; then
  grep -q GF_SECURITY_ADMIN_PASSWORD /etc/systemd/system/grafana-server.service.d/override.conf \
    || grafana-cli admin reset-admin-password "${GRAFANA_ADMIN_PASSWORD:-admin}" >/dev/null 2>&1 || true
fi

sleep 5
systemctl --no-pager --lines=0 status prometheus prometheus-node-exporter grafana-server | grep -E "Active|●" || true
curl -fsS localhost:9090/-/ready && echo " prometheus ok"
curl -fsS localhost:3000/api/health && echo
echo "==> done: http://<public-ip>:3000 (Grafana), :9090 (Prometheus)"
