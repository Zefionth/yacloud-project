output "folder_id" {
  description = "Каталог, в котором развёрнут проект"
  value       = var.folder_id
}

output "app_url" {
  description = "Публичный адрес приложения (HTTPS через NLB и nginx)"
  value       = local.app_url
}

output "subnet_a_id" {
  value = yandex_vpc_subnet.a.id
}

output "subnet_b_id" {
  value = yandex_vpc_subnet.b.id
}

output "nlb_public_ip" {
  description = "IP балансировщика"
  value       = yandex_vpc_address.nlb.external_ipv4_address[0].address
}

output "app_nodes" {
  description = "ВМ приложения: зона, внутренний IP, публичный IP для отладки"
  value = {
    for k, i in yandex_compute_instance.app : k => {
      zone       = i.zone
      internal   = i.network_interface[0].ip_address
      external   = i.network_interface[0].nat_ip_address
    }
  }
}

output "target_group_id" {
  description = "Target group с двумя ВМ приложения"
  value       = yandex_lb_target_group.app.id
}

output "ydb_endpoint" {
  value = yandex_ydb_database_serverless.main.ydb_api_endpoint
}

output "ydb_database" {
  value = yandex_ydb_database_serverless.main.database_path
}

output "buckets" {
  value = {
    static  = yandex_storage_bucket.static.bucket
    reports = yandex_storage_bucket.reports.bucket
    code    = yandex_storage_bucket.code.bucket
  }
}

output "function_id" {
  value = yandex_function.pdf.id
}


