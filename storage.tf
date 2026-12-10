# Object Storage: статика, PDF-отчёты, код для бутстрапа ВМ

data "yandex_iam_service_account" "tf" {
  name      = "sa-terraform"
  folder_id = var.folder_id
}

data "yandex_iam_service_account" "app" {
  name      = "sa-app"
  folder_id = var.folder_id
}

data "yandex_iam_service_account" "fn" {
  name      = "sa-fn"
  folder_id = var.folder_id
}

# Ключ для управления бакетами и объектами из Terraform.
resource "yandex_iam_service_account_static_access_key" "storage" {
  service_account_id = data.yandex_iam_service_account.tf.id
  description        = "Terraform: бакеты и объекты"
}

# Ключ для записи PDF из Cloud Function.
resource "yandex_iam_service_account_static_access_key" "fn_storage" {
  service_account_id = data.yandex_iam_service_account.fn.id
  description        = "Cloud Function: запись PDF в Object Storage"
}

# --- Публичный бакет со статикой SPA ---------------------------------------
resource "yandex_storage_bucket" "static" {
  bucket     = local.bucket_static
  access_key = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key = yandex_iam_service_account_static_access_key.storage.secret_key
  max_size   = 1073741824

  anonymous_access_flags {
    read = true
    list = false
  }

  cors_rule {
    allowed_methods = ["GET", "HEAD"]
    allowed_origins = ["*"]
    allowed_headers = ["*"]
    max_age_seconds = 3600
  }

  lifecycle_rule {
    id      = "old-versions"
    enabled = false
    noncurrent_version_expiration {
      days = 7
    }
  }
}

resource "yandex_storage_object" "static" {
  for_each = local.frontend_files

  bucket = yandex_storage_bucket.static.bucket
  key    = each.key
  source      = "${local.frontend_dir}/${each.key}"
  source_hash = filesha256("${local.frontend_dir}/${each.key}")
  content_type = lookup(
    local.content_types,
    lower(reverse(split(".", each.key))[0]),
    "application/octet-stream"
  )
  access_key = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key = yandex_iam_service_account_static_access_key.storage.secret_key
}

# --- Бакет с PDF-отчётами ---------------------------------------------------
resource "yandex_storage_bucket" "reports" {
  bucket     = local.bucket_reports
  access_key = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key = yandex_iam_service_account_static_access_key.storage.secret_key
  max_size   = 1073741824

  anonymous_access_flags {
    read = true
    list = false
  }

  lifecycle_rule {
    id      = "expire"
    enabled = true
    expiration {
      days = var.reports_ttl_days
    }
  }
}

# --- Бакет с артефактом приложения для первичной установки на ВМ -----------
resource "yandex_storage_bucket" "code" {
  bucket     = local.bucket_code
  access_key = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key = yandex_iam_service_account_static_access_key.storage.secret_key
  max_size   = 1073741824

  anonymous_access_flags {
    read = true
    list = false
  }
}

data "archive_file" "app" {
  type        = "tar.gz"
  source_dir  = "${path.module}/app"
  output_path = "${path.module}/build/app.tar.gz"
  excludes    = ["__pycache__", ".pytest_cache", "*.pyc", "tests"]
}

resource "yandex_storage_object" "app_bundle" {
  bucket       = yandex_storage_bucket.code.bucket
  key          = "app/latest.tar.gz"
  source       = data.archive_file.app.output_path
  source_hash  = data.archive_file.app.output_sha256
  content_type = "application/gzip"
  access_key   = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key   = yandex_iam_service_account_static_access_key.storage.secret_key
}

# Конфиги мониторинга и установщик — их скачивает cloud-init каждой ВМ группы.
resource "yandex_storage_object" "monitoring" {
  for_each = toset(concat(
    ["prometheus.yml"],
    [for f in fileset("${path.module}/monitoring/grafana", "*.yml") : "grafana/${f}"],
    [for f in fileset("${path.module}/monitoring/grafana/dashboards", "*.json") : "grafana/dashboards/${f}"],
    [for f in fileset("${path.module}/monitoring/grafana/alerting", "*.yml") : "grafana/alerting/${f}"],
  ))

  bucket       = yandex_storage_bucket.code.bucket
  key          = "monitoring/${each.key}"
  source       = "${path.module}/monitoring/${each.key}"
  source_hash  = filesha256("${path.module}/monitoring/${each.key}")
  content_type = "text/plain; charset=utf-8"
  access_key   = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key   = yandex_iam_service_account_static_access_key.storage.secret_key
}

resource "yandex_storage_object" "monitoring_installer" {
  bucket       = yandex_storage_bucket.code.bucket
  key          = "scripts/install-monitoring.sh"
  source       = "${path.module}/scripts/install-monitoring.sh"
  source_hash  = filesha256("${path.module}/scripts/install-monitoring.sh")
  content_type = "text/x-shellscript; charset=utf-8"
  access_key   = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key   = yandex_iam_service_account_static_access_key.storage.secret_key
}
