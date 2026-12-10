# VPC, подсети и security groups

resource "yandex_vpc_network" "main" {
  name        = local.net_name
  description = "Сеть проекта «Кухня на неделю»"
  labels      = local.tags
}

resource "yandex_vpc_subnet" "a" {
  name           = local.subnet_a
  description    = "Подсеть приложения и NLB (зона ru-central1-a)"
  zone           = var.zone
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_a]
  labels         = local.tags
}

resource "yandex_vpc_subnet" "b" {
  name           = local.subnet_b
  description    = "Резервная зона для целевой группы NLB (ru-central1-d)"
  zone           = local.zone_b
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_b]
  labels         = local.tags
}
