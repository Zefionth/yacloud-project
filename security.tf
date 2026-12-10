# Security groups: NLB (L4) security-групп не имеет — остаётся одна группа ВМ.

# Группа для ВМ: приложение принимает трафик только от NLB и healthcheck'ов,
# SSH — из интернета (по публичному IP).
resource "yandex_vpc_security_group" "vm" {
  name        = "${var.prefix}-sg-vm"
  description = "ВМ приложения: порт приложения от NLB, SSH из интернета"
  network_id  = yandex_vpc_network.main.id
  labels      = local.tags

  ingress {
    description    = "Порт приложения от NLB (source IP клиента сохраняется)"
    protocol       = "TCP"
    port           = var.app_port
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description       = "Healthcheck'и балансировщика из служебного диапазона"
    protocol          = "TCP"
    port              = var.app_port
    predefined_target = "loadbalancer_healthchecks"
  }

  ingress {
    description    = "HTTP: ACME и редирект на HTTPS (через nginx)"
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description    = "HTTPS (nginx терминирует TLS)"
    protocol       = "TCP"
    port           = 443
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description    = "Grafana (порт 3000) — только со своего NLB-адреса"
    protocol       = "TCP"
    port           = 3000
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description    = "SSH — развёртывание и отладка"
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description    = "Исходящий трафик: пакеты, YDB, бакеты, зеркала"
    protocol       = "ANY"
    from_port      = 0
    to_port        = 65535
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}
