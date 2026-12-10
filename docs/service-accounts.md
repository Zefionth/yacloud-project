# Сервисные аккаунты проекта

Четыре аккаунта: два «человеческих» (агент и Terraform) и два рантаймовых
(ВМ приложения и Cloud Function). Всё создаётся в одном каталоге
(`FOLDER_ID`), зона `ru-central1-a`.

| SA | Кто использует | Роли на каталог | Ключи |
|---|---|---|---|
| `sa-agent` | DSH-агент (я): `yc`, `terraform apply`, диагностика | `admin` | authorized key → `secrets/sa-agent.key.json` |
| `sa-terraform` | Terraform (локально/CI) | `editor`, `iam.serviceAccounts.user`, `vpc.publicAdmin` | authorized key → `secrets/sa-terraform.key.json`; S3-ключ → `secrets/tfstate.key.txt` |
| `sa-app` | ВМ приложения (runtime) | `storage.editor`, `ydb.editor`, `monium.metrics.writer`, `functions.functionInvoker` | нет — живёт на ВМ через metadata |
| `sa-fn` | Cloud Function | `storage.editor`, `ydb.editor`, `monium.metrics.writer` | нет — выдаётся функцией при деплое |

## Почему так

**`sa-agent` — `admin` на каталог.** Агенту нужно создавать сервисные аккаунты,
выдавать роли и ключи, а на это `editor` не способен: правка access bindings
требует `admin` (или `resource-manager.admin`). Каталог учебный и одноразовый,
поэтому `admin` здесь — сознательный компромисс: он не даёт доступа к биллингу
и организации, только к ресурсам каталога. После сдачи `admin` можно заменить на
`editor` + `iam.serviceAccounts.admin` + права на бакет — см. «Сузить права» ниже.

**`sa-terraform` — без `admin`.** Туда не входят `yandex_resourcemanager_folder_iam_member`
и создание ключей, поэтому Terraform физически не может выдать кому-то роль.
Роли `sa-app`/`sa-fn` выдаются не в Terraform, а в bootstrap-скрипте — это
осознанное решение, а не недоработка: IAM-биндинги меняются редко и не должны
пересоздаваться при каждом `apply`. `iam.serviceAccounts.user` нужен, чтобы
прикрепить `sa-app` к ВМ и `sa-fn` к функции.

**`vpc.publicAdmin`** — требование балансировщика: резервирование статического
публичного IP и создание Network Load Balancer требуют прав на публичные адреса
сети ([документация NLB](https://yandex.cloud/ru/docs/network-load-balancer/security/)).

**`sa-app` и `sa-fn` — минимум под сценарий.** Обоим нужен Object Storage
(статика, сгенерированные PDF) и serverless YDB (данные). `monium.metrics.writer`
оставлен на будущее (Monium в учебном облаке недоступен без биллинга, сейчас
метрики отдаются Prometheus — см. `docs/monitoring.md`). `functions.functionInvoker`
нужен ВМ, потому что приложение само вызывает функцию по HTTP с IAM-токеном и
получает от неё ссылку на PDF. Функции доступ к ВМ не нужен: она только читает
YDB и пишет файл в бакет.

## Команды

Запускать в авторизованной оболочке (локальный `yc init` или Cloud Shell).
Готовый скрипт: [`bootstrap/00-service-accounts.sh`](../bootstrap/00-service-accounts.sh).

```bash
export FOLDER_ID=<id каталога>
bash bootstrap/00-service-accounts.sh
```

Вручную то же самое выглядит так:

```bash
# 1. агент
yc iam service-account create --name sa-agent --folder-id "$FOLDER_ID"
SA_AGENT=$(yc iam service-account get --name sa-agent --folder-id "$FOLDER_ID" --format json | sed -n 's/.*"id": "\([^"]*\)".*/\1/p' | head -1)
yc resource-manager folder add-access-binding "$FOLDER_ID" --role admin --service-account-id "$SA_AGENT"
yc iam key create --service-account-id "$SA_AGENT" --output secrets/sa-agent.key.json

# 2. terraform
yc iam service-account create --name sa-terraform --folder-id "$FOLDER_ID"
SA_TF=$(yc iam service-account get --name sa-terraform --folder-id "$FOLDER_ID" --format json | sed -n 's/.*"id": "\([^"]*\)".*/\1/p' | head -1)
for r in editor iam.serviceAccounts.user vpc.publicAdmin; do
  yc resource-manager folder add-access-binding "$FOLDER_ID" --role "$r" --service-account-id "$SA_TF"
done
yc iam key create --service-account-id "$SA_TF" --output secrets/sa-terraform.key.json

# 3. рантайм
for name in sa-app sa-fn; do
  yc iam service-account create --name "$name" --folder-id "$FOLDER_ID"
  ID=$(yc iam service-account get --name "$name" --folder-id "$FOLDER_ID" --format json | sed -n 's/.*"id": "\([^"]*\)".*/\1/p' | head -1)
  for r in storage.editor ydb.editor monium.metrics.writer; do
    yc resource-manager folder add-access-binding "$FOLDER_ID" --role "$r" --service-account-id "$ID"
  done
  [ "$name" = sa-app ] && yc resource-manager folder add-access-binding "$FOLDER_ID" \
      --role functions.functionInvoker --service-account-id "$ID"
done

# 4. бакет под state + S3-ключ для Terraform
yc storage bucket create --name <bucket-name> --default-storage-class standard
yc storage bucket update --name <bucket-name> --versioning enabled
yc iam access-key create --service-account-id "$SA_TF" --description tfstate
```

Ключи кладём только в `secrets/` — каталог уже в `.gitignore`.

## Terraform: авторизация

Провайдер берёт authorized key `sa-terraform`:

```hcl
terraform {
  required_providers {
    yandex = { source = "yandex-cloud/yandex", version = "0.259.0" }
  }
}

provider "yandex" {
  # folder_id и zone приходят из переменных, ключ — из файла вне репозитория
  service_account_key_file = var.sa_key_file
  folder_id                = var.folder_id
  zone                     = var.zone
}
```

```bash
export TF_VAR_sa_key_file="$PWD/secrets/sa-terraform.key.json"
export TF_VAR_folder_id="$FOLDER_ID"
terraform init && terraform validate && terraform plan
```

State — в Object Storage (S3-совместимый backend, `endpoint = "storage.yandexcloud.net"`,
`use_lockfile = true`), ключ доступа из `secrets/tfstate.key.txt` подставляется
через `-backend-config` или `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`.
Просто `backend "s3" {}` в репозитории без секретов.

## Сузить права после сдачи

Заменить `admin` у `sa-agent` на:

```
editor
iam.serviceAccounts.admin
iam.serviceAccounts.keyAdmin
iam.serviceAccounts.accessKeyAdmin
iam.serviceAccounts.user
vpc.publicAdmin
monium.editor
storage.admin
```

и отозвать `admin`:

```bash
yc resource-manager folder remove-access-binding "$FOLDER_ID" \
  --role admin --service-account-id "$SA_AGENT"
```

## Что мне нужно от вас

1. `FOLDER_ID` каталога, в котором разворачиваем (или разрешение создать новый).
2. `secrets/sa-agent.key.json` — чтобы я мог работать с облаком.
3. Имя бакета для Terraform state (по умолчанию `urfu-tfstate-<суффикс>`).
4. Подтверждение темы проекта — см. `README.md`.
