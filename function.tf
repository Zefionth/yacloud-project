# Cloud Function: рендер PDF-списка покупок

data "archive_file" "pdf_function" {
  type        = "zip"
  source_dir  = "${path.module}/functions/pdf"
  output_path = "${path.module}/build/pdf-function.zip"
  excludes    = ["__pycache__", "*.pyc", ".pytest_cache"]
}

resource "yandex_function" "pdf" {
  name               = "${var.prefix}-pdf"
  description        = "PDF-отчёт со списком покупок"
  user_hash          = data.archive_file.pdf_function.output_sha256
  runtime            = "python312"
  entrypoint         = "index.handler"
  memory             = 512
  execution_timeout  = 60
  service_account_id = data.yandex_iam_service_account.fn.id
  labels             = merge(local.tags, { last_deploy = "2026-12-10t2" })

  package {
    bucket_name = yandex_storage_bucket.code.bucket
    object_name = yandex_storage_object.pdf_bundle.key
    sha_256     = data.archive_file.pdf_function.output_sha256
  }

  environment = {
    REPORTS_BUCKET = yandex_storage_bucket.reports.bucket
    S3_ACCESS_KEY  = yandex_iam_service_account_static_access_key.fn_storage.access_key
    S3_SECRET_KEY  = yandex_iam_service_account_static_access_key.fn_storage.secret_key
    S3_ENDPOINT    = "https://storage.yandexcloud.net"
  }
}

# Приложение вызывает функцию от имени sa-app (роль functions.functionInvoker выдана в bootstrap).

resource "yandex_storage_object" "pdf_bundle" {
  bucket      = yandex_storage_bucket.code.bucket
  key         = "functions/pdf.zip"
  source      = data.archive_file.pdf_function.output_path
  source_hash = data.archive_file.pdf_function.output_sha256
}
