# Наблюдаемость: Prometheus + Grafana (аналог Monium)

## Почему не Monium

Требование 08 допускает «Yandex Monium или аналогичный сервис». Monium в этом
облаке использовать нельзя: у учебного аккаунта нет привязанного биллингового
аккаунта, и Monium отказывается принимать любую телеметрию:

```
403 {"code":7,"message":"Access denied: project 'monuhstb42ac8da3r66a' has
no linked billing account. Please link a billing account to enable telemetry
write operations"}
```

Скриншот — `docs/monium-no-billing.png`, UI Monium: «Telemetry is not being
recorded, as there is no billing account linked». Поэтому на ВМ поднят
самостоятельный стек, функционально закрывающий требование (метрики +
дашборд с графиками + алерты и уведомления) и полностью описанный кодом.

## Архитектура

```
ВМ urfu-ig-1 (ru-central1-a)   ─┐            NLB 89.169.129.63
ВМ urfu-ig-2 (ru-central1-d)   ─┤            ├─ :80   → :8080 (API + SPA)
  каждая:                          │            └─ :3000 → :3000 (Grafana)
  ┌──────────────────────────────┐ │
  │ urfu-app :8080 (/metrics) ─┐ │ │
  │ node_exporter :9100 ───────┤ │ │
  │ prometheus :9090 ◄─────────┘ │ │  scrape 15s
  │ grafana :3000                │ │
  └──────────────────────────────┘ │
```

Стек стоит на **обеих** ВМ (обе в одной target group NLB, поэтому порт 3000
тоже балансируется). Минус такого решения: алерты срабатывают на каждой ВМ
независимо, и в вебхук прилетают дубли — для учебного проекта это осознанный
компромисс; при желании Grafana оставляется только на одной ВМ, а порт 3000
выносится на отдельный listener/группу.

- **Приложение** отдаёт метрики в формате Prometheus текстом на `GET /metrics`
  (`app/metrics.py`): `http_requests_total{method,route,status}`,
  `http_request_duration_seconds` (histogram), `urfu_app_up`, стандартные
  `process_*`. Метрики `/metrics` исключены из агрегатов дашборда и алертов,
  чтобы скрейпинг не искажал p95.
- **Prometheus** (`/etc/prometheus/prometheus.yml` из `monitoring/prometheus.yml`)
  скребёт `localhost:8080/metrics` (job `urfu`) и `localhost:9100` (job `node`),
  retention 10 дней.
- **Grafana** отдаёт дашборд и алерты из провижининга
  (`/etc/grafana/provisioning/` ← `monitoring/grafana/`), ничего не создаётся
  руками — при пересоздании ВМ всё восстановится из `scripts/install-monitoring.sh`.
- **Алерты** Grafana → контакт-поинт `webhook` → `POST /api/alerts/hook`
  приложения → таблица `alerts` в YDB → вкладка «Алерты» в SPA
  (`GET /api/alerts`, последние 50 записей). История переживает перезапуск
  приложения и ВМ. Почтовый канал не нужен.

## Что провижинится

| Файл | Что внутри |
|---|---|
| `monitoring/prometheus.yml` | job `urfu` (:8080/metrics), job `node` (:9100) |
| `monitoring/grafana/datasource.yml` | datasource Prometheus `http://127.0.0.1:9090` |
| `monitoring/grafana/dashboards/urfu-api.json` | дашборд «Кухня на неделю — API», uid `urfu-api`: RPS, доля 5xx, p50/p95, процесс, аптайм |
| `monitoring/grafana/alerting/rules.yml` | `urfu-api-down` (up==0, 2 мин, critical), `urfu-error-rate` (5xx > 10%, 5 мин, warning), `urfu-latency-p95` (p95 > 2 c, 5 мин, warning) |
| `monitoring/grafana/alerting/contact-points.yml` | webhook `http://127.0.0.1:8080/api/alerts/hook` |
| `monitoring/grafana/alerting/policies.yml` | маршрутизация всех алертов в webhook |

## Доступ

- Grafana: <http://89.169.129.63:3000> — логин `admin`, пароль в
  `secrets/grafana-admin.txt` (создаётся `scripts/install-monitoring.sh`,
  в git не попадает). Пароль задан через systemd drop-in
  `GF_SECURITY_ADMIN_PASSWORD`; сменить — поправить
  `/etc/systemd/system/grafana-server.service.d/override.conf` и перезапустить.
- Порты 9090/9100/3000 открыты только внутри ВМ; наружу Grafana выходит через
  отдельный listener NLB `:3000` (Terraform `nlb.tf`), в SG разрешён `:3000`.
- Prometheus UI наружу не выведен. Смотреть графики и состояние таргетов —
  в Grafana (`:3000`); зайти на ВМ по SSH можно (`make ssh HOST=<ip>`),
  публичные IP у ВМ есть для отладки.

## Установка и обновление

```bash
make monitoring            # залить stack на ВМ и перезапустить сервисы
# или вручную:
scripts/install-monitoring.sh
```

Скрипт ставит `prometheus`, `prometheus-node-exporter`, `grafana` из apt,
кладёт конфиги провижининга, заливает дашборд/алерты, включает сервисы и
перезапускает Grafana. Идемпотентен.

## Проверка

```bash
curl -s http://89.169.129.63:3000/api/health          # {"database":"ok",...}
curl -s http://89.169.129.63/metrics | head            # метрики приложения
curl -s 'http://89.169.129.63:3000/api/search?type=dash-db' -u admin:PW
curl -s http://89.169.129.63/api/alerts                # последние алерты в БД
```

Тест алерта (выполнен, зафиксирован в БД — см. `GET /api/alerts`):

```bash
ssh ubuntu@89.169.157.106 'sudo systemctl stop urfu-app'
# через ~2.5 мин в Grafana «API не отвечает» = Firing, вебхук уходит в приложение
ssh ubuntu@89.169.157.106 'sudo systemctl start urfu-app'
```

## Ограничения

- Один NLB на облако (`ylb.networkLoadBalancers.count = 1`), поэтому Grafana
  ходит через тот же балансировщик, что и API, отдельным TCP-listener.
- Grafana доступна по HTTP без TLS (NLB — L4, сертификат не подключить).
  Для учебного стенда принято; в проде закрывается ingress-прокси или ALB.
- Метрики живут в Prometheus на диске ВМ (retention 10 дней). ВМ preemptible —
  при пересоздании история теряется, конфигурация восстанавливается скриптом.
