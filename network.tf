# VPC, подсети и security groups

resource "yandex_vpc_network" "main" {
  name        = local.net_name
  description = "Сеть проекта «Кухня на неделю»"
  labels      = local.tags
}

# NAT: общий шлюз выхода в интернет для подсетей без собственных public IP.
resource "yandex_vpc_gateway" "nat" {
  name = "${var.prefix}-nat"

  shared_egress_gateway {}
}

resource "yandex_vpc_route_table" "nat" {
  name       = "${var.prefix}-rt-nat"
  network_id = yandex_vpc_network.main.id

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.nat.id
  }
}

resource "yandex_vpc_subnet" "a" {
  name           = local.subnet_a
  description    = "Подсеть приложения и NLB (зона ru-central1-a)"
  zone           = var.zone
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_a]
  route_table_id = yandex_vpc_route_table.nat.id
  labels         = local.tags
}

resource "yandex_vpc_subnet" "b" {
  name           = local.subnet_b
  description    = "Резервная зона для целевой группы NLB (ru-central1-d)"
  zone           = local.zone_b
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [local.cidr_b]
  route_table_id = yandex_vpc_route_table.nat.id
  labels         = local.tags
}
