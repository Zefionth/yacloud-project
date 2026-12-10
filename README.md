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

Публичный адрес: **http://89.169.129.63** (NLB → ВМ:8080).

## Архитектура

```
                     ┌────────────────────────────────────┐
 пользователь ──────▶│  Network Load Balancer (TCP :80)   │
                     └───────────────┬────────────────────┘
                                     │ target group → 10.10.0.25:8080
                                     ▼
                          ┌─────────────────────┐
                          │  ВМ Ubuntu 24.04    │
                          │  uvicorn :8080      │
                          │  ├─ SPA (frontend/) │
                          │  └─ /api/* FastAPI  │──────┐
                          └──────────┬──────────┘      │ HTTPS + IAM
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

- **Network Load Balancer** — единственная публичная точка, TCP 80 → ВМ:8080.
  Основной балансировщик РФ-облака, дешевле ALB и не требует `vpc.publicAdmin`
  сверх ролей проекта. Healthcheck — TCP :8080.
- **ВМ** — Ubuntu 24.04, cloud-init ставит python-venv, скачивает бандл приложения
  из `urfu-code` и поднимает systemd-сервис `urfu-app` (uvicorn, порт 8080).
  Тот же процесс отдаёт SPA из `/opt/urfu/frontend`, поэтому вход — один адрес.
- **YDB serverless** — таблицы `recipes` (состав рецепта в JSON), `menus`
  (меню недели в JSON), `reports` (кто/когда/какой PDF).
- **Cloud Function** — принимает от приложения позиции закупки, рисует PDF
  (fpdf2 + DejaVuSans для кириллицы), кладёт его в `urfu-reports` и возвращает
  абсолютный публичный URL.
- **Object Storage** — публичный бакет отчётов (TTL по `reports_ttl_days`),
  бакет кода (`urfu-code`) и бакет статики (`urfu-static`, задел на CDN).
- **VPC** — сеть, две подсети в зонах `ru-central1-a`/`ru-central1-d`,
  security-группы ВМ и NLB.

## Что закрывает требования

| № | Требование | Реализация |
|---|---|---|
| 1 | CRUD | рецепт: создать, список/поиск, карточка, правка, удаление. Дополнительно — меню недели и PDF-отчёт |
| 2 | Стек и версии | Python 3.12 + FastAPI, vanilla JS SPA без сборки. Версии зафиксированы в `app/requirements.txt` и `functions/pdf/requirements.txt` |
| 3 | Статика в Object Storage | `urfu-static`: публичный read, корректные `Content-Type`. CSS/JS/favicon грузятся браузером напрямую из бакета; ВМ отдаёт только HTML-оболочку SPA |
| 4 | Балансировщик | **Network Load Balancer**: статический IP, listener TCP :80, target group с healthcheck |
| 5 | Terraform | один корневой модуль: сеть, SG, бакеты, ВМ, YDB, функция, NLB; state — в Object Storage (`urfu-tfstate-<suffix>`), ключи вне репозитория (`secrets/`, `.gitignore`) |
| 6 | VPC | сеть `urfu-net`, подсети в `ru-central1-a` и `ru-central1-d`, правила SG и объяснение маршрутов (ниже) |
| 7 | Serverless | Cloud Function (PDF) + Serverless YDB (данные) |
| 8 | Наблюдаемость | приложение пишет метрики `urfu.api.*` в Monium; дашборд `cookbook-overview` создаётся из `monitoring/dashboard.json` (gRPC), алерт — в консоли: [`docs/monitoring.md`](docs/monitoring.md) |

## Сервисные аккаунты

| SA | Роли | Зачем |
|---|---|---|
| `sa-agent` | `admin` + `vpc.publicAdmin` | настройка через `yc`, выдача ролей, диагностика |
| `sa-terraform` | `editor`, `vpc.publicAdmin`, `iam.serviceAccounts.user` | Terraform: сеть, ВМ, NLB, бакеты, state |
| `sa-app` | `storage.editor`, `ydb.editor`, `functions.functionInvoker`, `monium.metrics.writer` | бэкенд на ВМ: YDB, бакеты, вызов функции |
| `sa-fn` | `storage.uploader` на `urfu-reports`, `monium.metrics.writer` | функция пишет PDF |

Подробности: [`docs/service-accounts.md`](docs/service-accounts.md),
[`bootstrap/00-service-accounts.sh`](bootstrap/00-service-accounts.sh).

## Маршруты в VPC

| Откуда | Куда | Порт | Правило |
|---|---|---|---|
| интернет | NLB | 80 | `ingress`, `0.0.0.0/0` |
| NLB / healthcheck | ВМ | 8080 | `ingress`, `0.0.0.0/0` + `predefined_target = loadbalancer_healthchecks` |
| админ | ВМ | 22 | `ingress`, `var.ssh_allowed_cidrs` |
| ВМ | интернет (YDB, Object Storage, зеркала) | any | `egress`, `0.0.0.0/0` |

NLB работает на L4 и security-групп не имеет; для ВМ создана отдельная группа
`urfu-sg-vm` в `security.tf` (лимит групп поднят квотой до 20).

## Как развернуть

Требуется: `yc` CLI, Terraform ≥ 1.6, ключ `sa-agent` в `secrets/sa-agent.key.json`,
`secrets/ssh_key` (+`ssh_key.pub`) для доступа к ВМ.

```bash
# 1) сервисные аккаунты, ключи, state-бакет (идемпотентно, из Cloud Shell или локально)
bash bootstrap/00-service-accounts.sh

# 2) Terraform: сеть, бакеты, YDB, ВМ, функция, NLB
make init
make apply

# 3) адреса
terraform output -raw app_url
terraform output -raw nlb_public_ip
terraform output -raw vm_external_ip

# 4) демо-данные и проверка PDF
BASE_URL=$(terraform output -raw app_url) bash scripts/seed.sh
```

`make build` собирает зависимости функции под linux/python3.12
(`functions/pdf/_vendor`, `fonts/DejaVuSans.ttf`), `make apply` запускает его сам.

### Обновление приложения (без пересоздания ВМ)

```bash
make deploy   # tar app/ + frontend/ → /opt/urfu, рестарт urfu-app, healthcheck
```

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

## Мониторинг

Приложение само пишет в Monium метрики `urfu.api.requests`,
`urfu.api.responses_5xx`, `urfu.api.latency_ms` (`app/metrics.py`, IAM-токен
сервисного аккаунта ВМ). Дашборд `cookbook-overview` уже создан и
пересоздаётся командой `make dashboard` из `monitoring/dashboard.json`
(дашборды доступны только по gRPC, REST отвечает 404). Алерты через API
недоступны (`POST /monitoring/v1/alerts` → 405) — создаются в консоли, шаги и
тест уведомления: [`docs/monitoring.md`](docs/monitoring.md).

Быстрый smoke-тест без Monitoring:

```bash
make health         # /api/health через NLB
make api-smoke      # список рецептов
make pdf            # PDF за текущую неделю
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

Квоты поднимаются через консоль → «Квоты» (заявка обрабатывается ~2–3 часа).
Зоны `ru-central1-b`/`f` в аккаунте не выделены — ресурсы создаются в `a` и `d`.

## Особенности окружения

- `releases.hashicorp.com` и `pypi.org` из РФ недоступны: Terraform — с зеркала
  Яндекса, провайдеры — из `terraform-mirror.yandexcloud.net` (глобальный
  `terraform.rc`), Python-пакеты — с зеркала Tsinghua (`/etc/pip.conf` на ВМ).
- ВМ preemptible (`var.vm_preemptible = true`) — дешёвый стенд; сервис
  поднимается автоматически после старта.
- NLB работает на L4: TLS и HTTP-роутинг не поддерживаются, сертификат не
  подключается. Для учебного проекта достаточно HTTP; при необходимости HTTPS
  добавляется через отдельный ALB либо reverse-proxy на ВМ.

## Структура репозитория

```
app/                 FastAPI: main.py, db.py, models.py, pdf_client.py, metrics.py
frontend/            SPA без сборки: index.html, app.js, styles.css (заливается в бакет)
functions/pdf/       Cloud Function: index.py + vendor + шрифт DejaVu
monitoring/          dashboard.json + vendored protos для gRPC-дашборда Monium
scripts/             build-function.sh, seed.sh, dashboard.sh, monitoring-read.sh
bootstrap/           00-service-accounts.sh
*.tf                 корневой Terraform-модуль (network, security, nlb, vm, ydb, storage, function)
docs/                service-accounts.md, monitoring.md
```
