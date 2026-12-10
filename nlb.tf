# Network Load Balancer: единственная публичная точка входа (L4, HTTP на 80)

resource "yandex_lb_target_group" "app" {
  name      = "${var.prefix}-tg"
  folder_id = var.folder_id

  dynamic "target" {
    for_each = local.app_nodes
    content {
      subnet_id = target.value.subnet_id
      address   = target.value.ipv4
    }
  }
}

resource "yandex_vpc_address" "nlb" {
  name = "${var.prefix}-nlb-ip2"

  external_ipv4_address {
    zone_id = var.zone
  }
}

resource "yandex_lb_network_load_balancer" "main" {
  name = "${var.prefix}-nlb"
  type = "external"

  # HTTP: отдаём nginx'у (ACME + редирект на HTTPS).
  listener {
    name        = "http"
    port        = 80
    target_port = 80
    protocol    = "tcp"

    external_address_spec {
      ip_version = "ipv4"
      address    = yandex_vpc_address.nlb.external_ipv4_address[0].address
    }
  }

  # HTTPS: nginx на ВМ терминирует TLS (сертификат Let's Encrypt).
  listener {
    name        = "https"
    port        = 443
    target_port = 443
    protocol    = "tcp"

    external_address_spec {
      ip_version = "ipv4"
      address    = yandex_vpc_address.nlb.external_ipv4_address[0].address
    }
  }

  # Grafana: мониторинг (аналог Monium для аккаунта без биллинга).
  listener {
    name        = "grafana"
    port        = 3000
    target_port = 3000
    protocol    = "tcp"

    external_address_spec {
      ip_version = "ipv4"
      address    = yandex_vpc_address.nlb.external_ipv4_address[0].address
    }
  }

  # Target group собирается из двух ВМ: фиксированные внутренние адреса,
  # обе зоны, healthcheck на /api/health.
  attached_target_group {
    target_group_id = yandex_lb_target_group.app.id

    healthcheck {
      name                = "http"
      interval            = 5
      timeout             = 2
      unhealthy_threshold = 3
      healthy_threshold   = 2

      tcp_options {
        port = var.app_port
      }
    }
  }
}
