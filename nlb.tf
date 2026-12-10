# Network Load Balancer: единственная публичная точка входа (L4, HTTP на 80)

resource "yandex_vpc_address" "nlb" {
  name = "${var.prefix}-nlb-ip2"

  external_ipv4_address {
    zone_id = var.zone
  }
}

resource "yandex_lb_target_group" "app" {
  name      = "${var.prefix}-tg-app"
  region_id = "ru-central1"

  target {
    subnet_id = yandex_vpc_subnet.a.id
    address   = yandex_compute_instance.app.network_interface[0].ip_address
  }

  target {
    subnet_id = yandex_vpc_subnet.b.id
    address   = yandex_compute_instance.app_b.network_interface[0].ip_address
  }
}

resource "yandex_lb_network_load_balancer" "main" {
  name = "${var.prefix}-nlb"
  type = "external"

  listener {
    name        = "http"
    port        = 80
    target_port = var.app_port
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
