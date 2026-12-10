# Мониторинг и алерты (Monium)

Наблюдаемость закрыта метриками самого приложения, которые оно пишет в
Monitoring API (Monium) каждую минуту, и дашбордом, созданным через gRPC API.

## Метрики приложения

`app/metrics.py` после каждого запроса копит счётчики и раз в минуту
(`METRICS_FLUSH_SECONDS`, по умолчанию 60 с) отправляет три метрики в проект
папки:

| Метрика | Что означает |
|---|---|
| `urfu.api.requests` | число запросов за окно |
| `urfu.api.responses_5xx` | из них ответов 5xx |
| `urfu.api.latency_ms` | среднее время ответа, мс |

Отправка идёт в `POST https://monitoring.api.cloud.yandex.net/monitoring/v2/data/write?service=custom&folderId=<folder>`
с IAM-токеном сервисного аккаунта ВМ (`sa-app`, роль `monium.metrics.writer`).
Имя сервиса обязательно — `custom`; `folderId` передаётся query-параметром,
а в теле время в RFC3339 и без `folderId` (иначе шард вернёт
`Cannot parse common JSON fields`).

Проверить, что метрики пишутся:

```bash
make monitoring-smoke   # чтение urfu.api.requests за последние 15 минут
```

## Дашборд

Дашборд `Кухня на неделю — обзор` (`cookbook-overview`, id `fbe59ko0h33rebdlvbfb`)
уже создан в папке `student-bbe184df1935`. Виджеты:

- «Запросы к API» — `urfu.api.requests`, `SUM` за минуту;
- «Ответы 5xx» — `urfu.api.responses_5xx`, `SUM`;
- «Время ответа, мс» — `urfu.api.latency_ms`, `AVG`.

Дашборды и их виджеты в публичном `cloudapi` есть только по gRPC, REST
(`/monitoring/v3/dashboards`) отвечает 404. Поэтому дашборд создаётся и
пересоздаётся из `monitoring/dashboard.json`:

```bash
make dashboard          # grpcurl DashboardService.Create/Update из monitoring/dashboard.json
```

Смотреть дашборд: консоль → **Monitoring** → **Дашборды** →
`Кухня на неделю — обзор`.

## Алерт на 5xx

Алерты через API недоступны: `/monitoring/v1/alerts` и `/monitoring/v1/channels`
работают только на чтение (`POST` → 405). Поэтому алерт создаётся в консоли
один раз.

1. **Monitoring** → **Алерты** → **Создать алерт**, имя `urfu-5xx`.
2. Условие: метрика `urfu.api.responses_5xx`, агрегация `SUM`, «больше 0»
   за 5 минут (порог можно поднять до 1–2, чтобы не шуметь на учебном стенде).
3. Канал уведомлений: e-mail (кнопка «Создать канал» → E-mail), подтвердить
   адрес.
4. Проверка: в карточке алерта нажать **«Проверить уведомление»** — на почту
   должно прийти тестовое письмо. Скриншот письма/статуса «Уведомление
   отправлено» — доказательство для сдачи.

Проверка «в бою» (после создания алерта):

```bash
# ломаем бэкенд: 5xx от NLB
ssh -i secrets/ssh_key ubuntu@$(terraform output -raw vm_external_ip) \
  'sudo systemctl stop urfu-app'
for i in $(seq 1 20); do curl -s -o /dev/null http://$(terraform output -raw nlb_public_ip)/api/recipes; sleep 3; done
# через 5-10 минут должно прийти письмо; возвращаем сервис:
ssh -i secrets/ssh_key ubuntu@$(terraform output -raw vm_external_ip) \
  'sudo systemctl start urfu-app'
```

## Smoke-тест без Monitoring

```bash
make health         # /api/health через NLB
make api-smoke      # список рецептов
make pdf            # PDF за текущую неделю
```
