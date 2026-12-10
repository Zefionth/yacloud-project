# Две ВМ приложения в двух зонах за NLB.
# Instance Group убрана: на квотах 10 vCPU/зону и коротком времени жизни
# учебного стенда важнее предсказуемость — ВМ создаются Terraform-ом напрямую,
# у каждой фиксированный внутренний IP, обе живут в target group в nlb.tf.

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2404-lts"
}

locals {
  app_nodes = {
    a = {
      zone      = var.zone
      subnet_id = yandex_vpc_subnet.a.id
      ipv4      = "10.10.0.10"
    }
    b = {
      zone      = local.zone_b
      subnet_id = yandex_vpc_subnet.b.id
      ipv4      = "10.10.1.10"
    }
  }
}

resource "yandex_compute_instance" "app" {
  for_each      = local.app_nodes
  name          = "${var.prefix}-app-${each.key}"
  description   = "Приложение «Кухня на неделю» (${each.value.zone})"
  zone          = each.value.zone
  platform_id   = "standard-v3"
  folder_id     = var.folder_id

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
    subnet_id          = each.value.subnet_id
    ip_address         = each.value.ipv4
    nat                = true
    security_group_ids = [yandex_vpc_security_group.vm.id]
  }

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
    user-data = templatefile("${path.module}/cloud-init.yaml.tpl", {
      app_port         = var.app_port
      ydb_endpoint     = "grpcs://${yandex_ydb_database_serverless.main.ydb_api_endpoint}"
      ydb_database     = yandex_ydb_database_serverless.main.database_path
      reports_bucket   = yandex_storage_bucket.reports.bucket
      code_bucket      = yandex_storage_bucket.code.bucket
      static_bucket    = yandex_storage_bucket.static.bucket
      function_id      = yandex_function.pdf.id
      folder_id        = var.folder_id
      grafana_password = local.grafana_admin_password
    })
  }

  service_account_id = data.yandex_iam_service_account.app.id

  labels = local.tags
}
