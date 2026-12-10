output "folder_id" {
  description = "Каталог, в котором развёрнут проект"
  value       = var.folder_id
}

output "app_url" {
  description = "Публичный адрес приложения (через NLB)"
  value       = local.app_url
}

output "nlb_public_ip" {
  description = "IP балансировщика"
  value       = yandex_vpc_address.nlb.external_ipv4_address[0].address
}

output "vm_external_ip" {
  description = "Публичный IP ВМ (для SSH/администрирования)"
  value       = yandex_compute_instance.app.network_interface[0].nat_ip_address
}

output "vm_external_ip_b" {
  description = "Публичный IP второй ВМ (для SSH/администрирования)"
  value       = yandex_compute_instance.app_b.network_interface[0].nat_ip_address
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
