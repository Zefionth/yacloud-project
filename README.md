# Кухня на неделю

Учебный облачный проект по [требованиям УрФУ 2026](https://urfuproject2026.website.yandexcloud.net/#requirements):
CRUD-приложение в Yandex Cloud, развёрнутое одним Terraform-проектом, с сетевым
балансировщиком, serverless-хранилищем и serverless-функцией.

**Идея.** Личная кулинарная база: рецепты с ингредиентами, шагами и тегами.
Приложение собирает меню на неделю и по кнопке генерирует PDF — список покупок,
в котором одинаковые ингредиенты из разных рецептов складываются вместе.
PDF-файл собирает Cloud Function, кладёт его в Object Storage и возвращает ссылку.

Картинок нет: весь контент текстовый, PDF тоже текстовый. Это снимает возню с
рендером изображений и оставляет serverless-сценарий честным — функция реально
считает и публикует артефакт.

Почему не to-do и не трекер привычек: сущность — рецепт с составом, а сервис
делает то, чего не умеет обычный CRUD, — планирует неделю и считает закупку.

Публичный адрес: **https://89-169-129-63.sslip.io** (NLB → nginx :443 → uvicorn :8080).
HTTP на :80 отдаёт только ACME-челлендж и редирект на HTTPS; сертификат —
Let's Encrypt на имя `89-169-129-63.sslip.io`, которое `sslip.io` резолвит
в IP балансировщика (домен покупать не нужно).

## Архитектура

```
                     ┌────────────────────────────────────┐
 пользователь ──────▶│  NLB (TCP :80 и :443)               │
                     └───────────────┬────────────────────┘
                     target group urfu-tg ← две ВМ
                                     ▼
              ┌──────────────────────────────┐
              │  nginx (TLS :443) → uvicorn  │
              │  ├─ SPA (frontend/)          │
              │  ├─ /api/* FastAPI           │
              │  └─ /metrics (Prometheus)    │──────┐
              └──────────┬───────────────────┘      │ HTTPS + IAM
                                     │ YDB SDK         ▼
                          ┌──────────▼──────────┐  ┌──────────────────────┐
                          │  Serverless YDB     │  │  Cloud Function      │
                          │  recipes / menus /  │◀─│  python312 + fpdf2   │
                          │  reports            │  │  (HTTPS endpoint)    │
                          └─────────────────────┘  └──────────┬───────────┘
                                                              │ put_object
                                                   ┌──────────▼───────────┐
                                                   │ Object Storage       │
                                                   │ urfu-reports (PDF)   │
                                                   └──────────────────────┘
```

- **Network Load Balancer** — единственная публичная точка: TCP :80 → ВМ:80
  (ACME + редирект), TCP :443 → ВМ:443 (TLS), TCP :3000 → Grafana.
  Основной балансировщик РФ-облака, дешевле ALB и не требует `vpc.publicAdmin`
  сверх ролей проекта. Healthcheck — TCP :8080, target group содержит обе ВМ.
- **nginx + Let's Encrypt** на каждой ВМ: терминирует TLS на :443 и проксирует
  в uvicorn :8080; HTTP закрыт редиректом. Сертификат выпускается
  `scripts/setup-https.sh` (имя sslip.io от IP балансировщика) и раскладывается
  на обе ВМ. Таймер `certbot.timer` на ВМ отключён: ACME-челлендж за NLB может
  попасть на любую ВМ, поэтому продление — `FORCE_RENEW=1 bash scripts/setup-https.sh`
  (скрипт на время выпуска выводит "лишние" ВМ из target group).
- **Две ВМ приложения** — `yandex_compute_instance` с `for_each`: зоны
  `ru-central1-a`/`ru-central1-d`, фиксированные внутренние адреса 10.10.0.10 и
  10.10.1.10, публичный IP для отладки (`nat = true`), сервисный аккаунт
  `sa-app`. Обе ВМ — цели target group `urfu-tg`; healthcheck — TCP :8080.
  Cloud-init ставит python-venv, скачивает бандл из `urfu-code`, поднимает
  systemd-сервис `urfu-app`; тот же процесс отдаёт SPA, поэтому вход — один
  адрес. Исходящий трафик — через **NAT-шлюз** (`urfu-nat` + `urfu-rt-nat`).
  Instance Group сознательно не используется: на этом стенде она зацикливалась
  на `AWAITING_STARTUP_DURATION` и плодила инстансы, а `rolling-recreate`
  падал на несовпадении metadata операции — две обычные ВМ предсказуемее.
- **Grafana/Prometheus** — на обеих ВМ, слушают 3000, доступны через NLB :3000.
- **YDB serverless** — таблицы `recipes` (состав рецепта в JSON), `menus`
  (меню недели в JSON), `reports` (кто/когда/какой PDF).
- **Cloud Function** — принимает от приложения позиции закупки, рисует PDF
  (fpdf2 + DejaVuSans для кириллицы), кладёт его в `urfu-reports` и возвращает
  абсолютный публичный URL.
- **Object Storage** — публичный бакет отчётов (TTL по `reports_ttl_days`),
  бакет кода (`urfu-code`) и бакет статики (`urfu-static`, задел на CDN).
- **VPC** — сеть, две подсети в зонах `ru-central1-a`/`ru-central1-d`,
  security-группы ВМ, NAT-шлюз с таблицей маршрутов для обеих подсетей.

## Что закрывает требования

| № | Требование | Реализация |
|---|---|---|
| 1 | CRUD | рецепт: создать, список/поиск, карточка, правка, удаление. Дополнительно — меню недели и PDF-отчёт |
| 2 | Стек и версии | Python 3.12 + FastAPI, vanilla JS SPA без сборки. Версии зафиксированы в `app/requirements.txt` и `functions/pdf/requirements.txt` |
| 3 | Статика в Object Storage | `urfu-static`: публичный read, корректные `Content-Type`. CSS/JS/favicon грузятся браузером напрямую из бакета; ВМ отдаёт только HTML-оболочку SPA |
| 4 | Балансировщик + HTTPS | **Network Load Balancer**: статический IP, listener'ы TCP :80/:443, target group с healthcheck; TLS — Let's Encrypt на nginx, HTTP редиректит на HTTPS |
| 5 | Terraform | один корневой модуль: сеть, SG, бакеты, ВМ, YDB, функция, NLB; state — в Object Storage (`urfu-tfstate-<suffix>`), ключи вне репозитория (`secrets/`, `.gitignore`) |
| 6 | VPC | сеть `urfu-net`, подсети в `ru-central1-a` и `ru-central1-d`, правила SG и объяснение маршрутов (ниже) |
| 7 | Serverless | Cloud Function (PDF) + Serverless YDB (данные) |
| 8 | Наблюдаемость | Prometheus + Grafana на ВМ (аналог Monium — он требует биллинг): `/metrics` у приложения, дашборд с графиками, 3 алерта с вебхуком в приложение. Детали: [`docs/monitoring.md`](docs/monitoring.md) |

## Сервисные аккаунты

| SA | Роли | Зачем |
|---|---|---|
| `sa-agent` | `admin` + `vpc.publicAdmin` | настройка через `yc`, выдача ролей, диагностика |
| `sa-terraform` | `editor`, `vpc.publicAdmin`, `iam.serviceAccounts.user` | Terraform: сеть, ВМ, NLB, бакеты, state |
| `sa-app` | `storage.editor`, `ydb.editor`, `functions.functionInvoker`, `monium.metrics.writer` | бэкенд на ВМ: YDB, бакеты, вызов функции |
| `sa-fn` | `storage.uploader` на `urfu-reports`, `monium.metrics.writer` | функция пишет PDF |
| `ig-operator` | `compute.editor`, `load-balancer.editor`, `iam.serviceAccounts.user` | создавался под Instance Group; в текущей схеме не используется (ВМ ходят под `sa-app`) |

Подробности: [`docs/service-accounts.md`](docs/service-accounts.md),
[`bootstrap/00-service-accounts.sh`](bootstrap/00-service-accounts.sh).

## Маршруты в VPC

| Откуда | Куда | Порт | Правило |
|---|---|---|---|
| интернет | NLB | 80, 443, 3000 | `ingress`, `0.0.0.0/0` |
| NLB | ВМ | 80 (ACME + редирект), 443 (nginx TLS), 3000 (Grafana) | `ingress`, `0.0.0.0/0` |
| NLB / healthcheck | ВМ | 8080 | `ingress`, `0.0.0.0/0` + `predefined_target = loadbalancer_healthchecks` |
| админ | ВМ | 22 | `ingress`, `var.ssh_allowed_cidrs` |
| интернет | ВМ | 3000 | `ingress`, `0.0.0.0/0` (Grafana через NLB) |
| ВМ | интернет (YDB, Object Storage, зеркала) | any | `egress`, `0.0.0.0/0` |
| подсети a/d | интернет | any | NAT-шлюз `urfu-nat` + `urfu-rt-nat` (static_route `0.0.0.0/0`) |

NLB работает на L4 и security-групп не имеет; для ВМ создана отдельная группа
`urfu-sg-vm` в `security.tf` (лимит групп поднят квотой до 20).

## Как развернуть

Требуется: `yc` CLI, Terraform ≥ 1.6, ключ `sa-agent` в `secrets/sa-agent.key.json`,
пара `secrets/ssh_key`/`secrets/ssh_key.pub` (для `make deploy` и отладки).

```bash
# 1) сервисные аккаунты, ключи, state-бакет (идемпотентно, из Cloud Shell или локально)
bash bootstrap/00-service-accounts.sh

# 2) Terraform: сеть, бакеты, YDB, ВМ, функция, NLB
make init
make apply

# 3) HTTPS: nginx + сертификат Let's Encrypt на обеих ВМ (идемпотентно)
bash scripts/setup-https.sh

# 4) адреса
terraform output -raw app_url
terraform output -raw nlb_public_ip
terraform output -json app_nodes    # зона, внутренний и внешний IP каждой ВМ

# 5) демо-данные и проверка PDF
BASE_URL=$(terraform output -raw app_url) bash scripts/seed.sh
```

`make build` собирает зависимости функции под linux/python3.12
(`functions/pdf/_vendor`, `fonts/DejaVuSans.ttf`), `make apply` запускает его сам.

### Обновление приложения

Код можно доставлять двумя путями.

1. Через cloud-init (медленно, зато без SSH): `terraform apply` обновляет бандл
   `app/latest.tar.gz` в `urfu-code`, затем
   `terraform apply -replace='yandex_compute_instance.app["a"]'` (и то же для `"b"`).
   ВМ пересоздаётся и на старте скачивает свежий бандл.
2. По SSH (быстро, `make deploy`): `scripts/deploy.sh` раскладывает `app/` и
   `frontend/` на обе ВМ и перезапускает сервис. Цель `make deploy` вызывает
   тот же скрипт; IP берутся из `terraform output -json app_nodes`.

```bash
bash scripts/deploy.sh         # или: make deploy
```

### SSH-отладка

```bash
make ssh HOST=51.250.73.102    # ВМ в зоне a
make logs HOST=51.250.73.102   # journalctl -u urfu-app
```

Если публичный IP не нужен, у ВМ можно выставить `nat = false` и ходить через
NLB/графики — но для отладки на стенде публичный IP оставлен.

### Обновление Cloud Function

Провайдер `yandex-cloud` обновляет метаданные функции, но **не публикует новую
версию** при изменении пакета, поэтому деплой кода функции — отдельный шаг:

```bash
make deploy-function   # build → terraform apply (перезаливка zip в urfu-code)
                       # → yc serverless function version create --package-bucket-name ...
```

## Разработка локально

```bash
uv venv && uv pip install -r app/requirements.txt
YDB_ENDPOINT=... YDB_DATABASE=... YDB_SA_KEY_FILE=secrets/sa-terraform.key.json \
  uvicorn app.main:app --reload --port 8080
```

## API

| Метод | Путь | Что делает |
|---|---|---|
| GET | `/api/health` | healthcheck для NLB |
| GET | `/api/recipes?q=&tag=` | список/поиск рецептов |
| POST | `/api/recipes` | создать рецепт |
| GET | `/api/recipes/{id}` | карточка |
| PUT | `/api/recipes/{id}` | правка |
| DELETE | `/api/recipes/{id}` | удаление |
| GET | `/api/menu/{week}` | меню недели (`2026-W50`) |
| PUT | `/api/menu/{week}` | сохранить меню |
| POST | `/api/menu/{week}/purchases` | собрать покупки, сгенерировать PDF, вернуть абсолютный URL |

## Мониторинг и алерты

Требование 08 — метрики, дашборд с графиками и алертинг. Monium недоступен:
в учебном облаке нет привязанного биллингового аккаунта, а Monium без него
отказывается принимать телеметрию (`403 ... has no linked billing account`,
см. `docs/monium-no-billing.png`). Поэтому на ВМ поднят **самостоятельный
стек «аналог Monium»**: Prometheus + node_exporter + Grafana.

- **Метрики**: приложение отдаёт Prometheus-формат на `GET /metrics`
  (`http_requests_total{method,route,status}`,
  `http_request_duration_seconds` (histogram), `urfu_app_up`, плюс стандартные
  `process_*`); Prometheus скребёт его и node_exporter на ВМ.
- **Дашборд**: Grafana `http://89.169.129.63:3000` (логин `admin`, пароль — в
  `secrets/grafana-admin.txt`). Дашборд «Кухня на неделю — API» (uid
  `urfu-api`) и все datasource/alerts провижинятся из репозитория
  (`monitoring/grafana/`) — переживают перезапуск и пересоздание ВМ.
- **Алерты**: `urfu-api-down` (up==0, critical, 2 мин), `urfu-error-rate`
  (5xx > 10%, warning), `urfu-latency-p95` (p95 > 2 c, warning). Уведомления
  уходят вебхуком в приложение (`POST /api/alerts/hook`), оно складывает их в
  YDB, а фронтенд показывает во вкладке «Алерты» — алерт виден и без почты.

Подробности, установка и проверка: [`docs/monitoring.md`](docs/monitoring.md).

Быстрый smoke-тест:

```bash
make health         # /api/health через NLB
make api-smoke      # список рецептов
make pdf            # PDF за текущую неделю
curl http://89.169.129.63/metrics | head   # метрики для Prometheus
```

## Лимиты и квоты (учебный аккаунт)

| Квота | Значение | Комментарий |
|---|---|---|
| `compute.instances.count` | поднят до 20 | изначально 2, занято чужими ВМ |
| `vpc.securityGroups.count` | поднят до 20 | было 15 — не хватало на две группы проекта |
| `compute.hddDisks.size` (ru-central1-a) | 106 GiB | диск ВМ — HDD, SSD-квота исчерпана |
| `ylb.networkLoadBalancers.count` | 1 | **один NLB на облако** — второй создать нельзя, пересоздание только через `terraform destroy -target` |
| `alb.*` | — | ALB не используется, но квота `alb.loadBalancers.count` = 1 |
| `vpc.externalStaticAddresses.count` | 2 | один статический IP занят NLB |
| `compute.instanceCores.count.ru-central1-a` | поднят до 7 | на две ВМ (по 2 vCPU) |
| `compute.instanceCores.count.ru-central1-d` | поднят до 6 | вторая ВМ в зоне d |

Квоты поднимаются через консоль → «Квоты» (заявка обрабатывается ~2–3 часа,
в нашем случае пришла за минуты). Дисковую квоту не просили: `ru-central1-d`
держит 53/71 GiB, 10 GiB на вторую ВМ влезают.
Зоны `ru-central1-b`/`f` в аккаунте не выделены — ресурсы создаются в `a` и `d`.

## Особенности окружения

- `releases.hashicorp.com` и `pypi.org` из РФ недоступны: Terraform — с зеркала
  Яндекса, провайдеры — из `terraform-mirror.yandexcloud.net` (глобальный
  `terraform.rc`), Python-пакеты — с pypi.org (`/etc/pip.conf` на ВМ; IPv6 в сети
  ВМ отключён, иначе pip выбирает нерабочий AAAA).
- ВМ preemptible (`var.vm_preemptible = true`) — дешёвый стенд; сервис
  поднимается автоматически после старта. ВМ две, в разных зонах, NLB
  переключает трафик на живую (проверено: при остановленной `urfu-app`
  сайт отвечает 200 с `urfu-app-b`).
- NLB работает на L4: TLS не терминирует, поэтому HTTPS сделан reverse-proxy
  на ВМ (nginx + сертификат Let's Encrypt, `scripts/setup-https.sh`), а NLB
  просто пробрасывает :443 на :443. Тот же результат можно получить на ALB,
  но NLB дешевле и не требует `vpc.publicAdmin`.

## Структура репозитория

```
app/                 FastAPI: main.py, db.py, models.py, pdf_client.py, metrics.py
frontend/            SPA без сборки: index.html, app.js, styles.css (заливается в бакет)
functions/pdf/       Cloud Function: index.py + vendor + шрифт DejaVu
monitoring/          prometheus.yml + grafana/ (datasource, dashboard, alerts, contact point)
scripts/             build-function.sh, seed.sh, install-monitoring.sh, deploy-function.sh
bootstrap/           00-service-accounts.sh
*.tf                 корневой Terraform-модуль (network, security, nlb, vm, ydb, storage, function)
docs/                service-accounts.md, monitoring.md
```
