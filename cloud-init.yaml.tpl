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
  - path: /etc/pip.conf
    permissions: "0644"
    content: |
      [global]
      index-url = https://pypi.tuna.tsinghua.edu.cn/simple
      trusted-host = pypi.tuna.tsinghua.edu.cn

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

runcmd:
  - mkdir -p /opt/urfu
  - curl -fsSL "${code_url}" -o /tmp/app.tar.gz
  - tar -xzf /tmp/app.tar.gz -C /opt/urfu
  - python3 -m venv /opt/urfu/venv
  - /opt/urfu/venv/bin/pip install --no-cache-dir -q -r /opt/urfu/requirements.txt
  - chown -R ubuntu:ubuntu /opt/urfu
  - systemctl daemon-reload
  - systemctl enable --now urfu-app
  - systemctl restart urfu-app

final_message: "urfu app is up"
