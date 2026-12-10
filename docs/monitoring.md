# Мониторинг и алерты

Провайдер `yandex-cloud` для Terraform умеет создавать дашборды
(`yandex_monitoring_dashboard`), но виджеты с `chart_id` не сходятся при
повторном `apply`, а алертов в схеме нет совсем. Поэтому наблюдаемость
настраивается руками — один раз, по шагам ниже.

## Что мониторить

| Метрика | Источник | Зачем |
|---|---|---|
| `alb.request_count` | NLB → Monitoring | трафик на балансировщик |
| `alb.response_5xx_count_per_second` | NLB | ошибки бэкенда |
| `alb.request_latency_p95_seconds` | NLB | деградация ВМ |
| `compute.cpu_utilization_percentage` | ВМ | перегрузка |
| `function.invocations` | Cloud Function | вызовы PDF-функции |
| `function.errors` | Cloud Function | падения рендера |

## Дашборд

1. Консоль → **Monitoring** → **Дашборды** → **Создать дашборд**, имя `urfu-cookbook`.
2. Добавить виджеты:
   - **Chart** → метрика `alb.request_count`, агрегация `SUM`, окно 5 минут;
   - **Chart** → `alb.response_5xx_count_per_second`, `SUM`;
   - **Chart** → `alb.request_latency_p95_seconds`, `AVG`;
   - **Chart** → `compute.cpu_utilization_percentage` для инстанса ВМ;
   - **Chart** → `function.invocations` и `function.errors`.
3. Сохранить дашборд и закрепить ссылку в описании проекта.

## Алерт на 5xx

1. **Monitoring** → **Алерты** → **Создать алерт**, имя `urfu-5xx`.
2. Метрика `alb.response_5xx_count_per_second`, условие: `> 0.1` за 5 минут.
3. Канал уведомлений: e-mail (или Telegram-бот через webhook).
4. Проверка «в бою»:

```bash
# ломаем бэкенд
ssh -i secrets/ssh_key ubuntu@$(terraform output -raw vm_external_ip) \
  'sudo systemctl stop urfu-app'
# ждём 5-10 минут — должно прийти уведомление
ssh -i secrets/ssh_key ubuntu@$(terraform output -raw vm_external_ip) \
  'sudo systemctl start urfu-app'
```

## Smoke-тест без Monitoring

```bash
make health       # 200 и {"status":"ok"}
make api-smoke    # список рецептов
make pdf          # PDF за текущую неделю, ссылка на storage.yandexcloud.net
```

## Метрики приложения (Monium)

`sa-app` и `sa-fn` имеют роль `monium.metrics.writer` — приложение и функция
могут писать собственные метрики (например, время генерации PDF). Сейчас
используется только инфраструктурная телеметрия; пользовательские метрики —
задел на развитие.
