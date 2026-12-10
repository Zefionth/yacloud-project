#cloud-config
package_update: true
package_upgrade: false

packages:
  - python3-venv
  - python3-pip
  - curl
  - tar
  - git

write_files:
  # pip без зеркал: pypi.org в этой сети доступен, а сторонние зеркала — нет.
  - path: /etc/pip.conf
    permissions: "0644"
    content: |
      [global]
      index-url = https://pypi.org/simple
      retries = 5
      timeout = 60

  # В сети ВМ IPv6 есть только на lo: если резолвер отдаёт AAAA первым,
  # pip/curl падают с Errno 101. Отключаем IPv6 целиком.
  - path: /etc/sysctl.d/99-disable-ipv6.conf
    permissions: "0644"
    content: |
      net.ipv6.conf.all.disable_ipv6 = 1
      net.ipv6.conf.default.disable_ipv6 = 1

  - path: /etc/urfu/app.env
    permissions: "0644"
    content: |
      APP_PORT=${app_port}
      YDB_ENDPOINT=${ydb_endpoint}
      YDB_DATABASE=${ydb_database}
      REPORTS_BUCKET=${reports_bucket}
      FUNCTION_ID=${function_id}
      FOLDER_ID=${folder_id}

  - path: /etc/systemd/system/urfu-app.service
    permissions: "0644"
    content: |
      [Unit]
      Description=Cookbook API (FastAPI)
      After=network-online.target
      Wants=network-online.target

      [Service]
      Type=simple
      WorkingDirectory=/opt/urfu
      EnvironmentFile=/etc/urfu/app.env
      ExecStart=/opt/urfu/venv/bin/uvicorn main:app --host 0.0.0.0 --port ${app_port}
      Restart=always
      RestartSec=3
      User=ubuntu
      Group=ubuntu

      [Install]
      WantedBy=multi-user.target

  # Скрипт ставит мониторинг из конфигов, которые качаем из бакета кода.
  # Тот же самый scripts/install-monitoring.sh, что лежит в репозитории.
  - path: /usr/local/sbin/urfu-monitoring.sh
    permissions: "0755"
    content: |
      #!/usr/bin/env bash
      set -euo pipefail
      base="https://storage.yandexcloud.net/${code_bucket}"
      mkdir -p /opt/urfu/monitoring/grafana/dashboards /opt/urfu/monitoring/grafana/alerting /opt/urfu/scripts
      for f in prometheus.yml grafana/datasource.yml grafana/dashboards.yml \
               grafana/dashboards/urfu-api.json \
               grafana/alerting/contact-points.yml \
               grafana/alerting/policies.yml \
               grafana/alerting/rules.yml; do
        curl -fsSL "$base/monitoring/$f" -o "/opt/urfu/monitoring/$f"
      done
      curl -fsSL "$base/scripts/install-monitoring.sh" -o /opt/urfu/scripts/install-monitoring.sh
      chmod +x /opt/urfu/scripts/install-monitoring.sh
      GRAFANA_ADMIN_PASSWORD='${grafana_password}' bash /opt/urfu/scripts/install-monitoring.sh

runcmd:
  - sysctl --system
  - mkdir -p /opt/urfu
  - curl -fsSL "https://storage.yandexcloud.net/${code_bucket}/app/latest.tar.gz" -o /tmp/app.tar.gz
  - tar -xzf /tmp/app.tar.gz -C /opt/urfu
  # HTML-оболочку SPA берём из бакета статики: там же styles.css и app.js,
  # которые index.html подключает абсолютными ссылками.
  - curl -fsSL "https://storage.yandexcloud.net/${static_bucket}/index.html" -o /opt/urfu/index.html
  - python3 -m venv /opt/urfu/venv
  - for i in 1 2 3; do /opt/urfu/venv/bin/pip install --no-cache-dir -r /opt/urfu/requirements.txt && break; sleep 10; done
  - chown -R ubuntu:ubuntu /opt/urfu
  - systemctl daemon-reload
  - systemctl enable --now urfu-app
  - systemctl restart urfu-app
  # Мониторинг ставим после приложения и не роняем cloud-init, если он не встал.
  - /usr/local/sbin/urfu-monitoring.sh || echo "monitoring install failed, see journalctl"

final_message: "urfu app is up"
