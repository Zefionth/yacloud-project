# ВМ приложения: FastAPI за ALB

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

resource "yandex_compute_instance" "app" {
  name        = "${var.prefix}-app"
  description = "Приложение «Кухня на неделю»"
  zone        = var.zone
  labels      = local.tags

  platform_id = "standard-v3"

  resources {
    cores  = var.vm_cores
    memory = var.vm_memory_gb
  }

  scheduling_policy {
    preemptible = var.vm_preemptible
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = var.vm_disk_gb
      type     = var.vm_disk_type
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.a.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.vm.id]
  }

  service_account_id = data.yandex_iam_service_account.app.id

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
    user-data = templatefile("${path.module}/cloud-init.yaml.tpl", {
      app_port       = var.app_port
      ydb_endpoint   = "grpcs://${yandex_ydb_database_serverless.main.ydb_api_endpoint}"
      ydb_database   = yandex_ydb_database_serverless.main.database_path
      static_bucket  = yandex_storage_bucket.static.bucket
      reports_bucket = yandex_storage_bucket.reports.bucket
      code_url       = "https://storage.yandexcloud.net/${yandex_storage_bucket.code.bucket}/app/latest.tar.gz"
      function_id    = yandex_function.pdf.id
      folder_id      = var.folder_id
    })
  }
}

# Вторая ВМ в зоне d — второй target NLB (отказоустойчивость, требование «минимум 2 зоны»).
resource "yandex_compute_instance" "app_b" {
  name        = "${var.prefix}-app-b"
  description = "Приложение «Кухня на неделю» — вторая зона"
  zone        = local.zone_b
  labels      = local.tags

  platform_id = "standard-v3"

  resources {
    cores  = var.vm_cores
    memory = var.vm_memory_gb
  }

  scheduling_policy {
    preemptible = var.vm_preemptible
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      size     = var.vm_disk_gb
      type     = var.vm_disk_type
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.b.id
    ip_address         = "10.10.1.10"
    nat                = true
    security_group_ids = [yandex_vpc_security_group.vm.id]
  }

  service_account_id = data.yandex_iam_service_account.app.id

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
    user-data = templatefile("${path.module}/cloud-init.yaml.tpl", {
      app_port       = var.app_port
      ydb_endpoint   = "grpcs://${yandex_ydb_database_serverless.main.ydb_api_endpoint}"
      ydb_database   = yandex_ydb_database_serverless.main.database_path
      static_bucket  = yandex_storage_bucket.static.bucket
      reports_bucket = yandex_storage_bucket.reports.bucket
      code_url       = "https://storage.yandexcloud.net/${yandex_storage_bucket.code.bucket}/app/latest.tar.gz"
      function_id    = yandex_function.pdf.id
      folder_id      = var.folder_id
    })
  }
}
