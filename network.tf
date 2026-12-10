# VPC, подсети и security groups

resource "yandex_vpc_network" "main" {
  name        = local.net_name
  description = "Сеть проекта «Кухня на неделю»"
  labels      = local.tags
}

resource "yandex_vpc_subnet" "a" {
  name           = local.subnet_a
  description    = "Подсеть для ALB и приложения"
  zone           = var.zone
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_a]
  labels         = local.tags
}

resource "yandex_vpc_subnet" "b" {
  name           = local.subnet_b
  description    = "Вторая подсеть: ALB требует как минимум две зоны"
  zone           = local.zone_b
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_b]
  labels         = local.tags
}
