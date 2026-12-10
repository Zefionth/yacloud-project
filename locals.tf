locals {
  net_name   = "${var.prefix}-net"
  subnet_a   = "${var.prefix}-subnet-a"
  subnet_b   = "${var.prefix}-subnet-b"
  cidr_a     = "10.10.0.0/24"
  cidr_b     = "10.10.1.0/24"
  sg_vm_name = "${var.prefix}-sg-vm"
  zone       = var.zone
  zone_b     = "ru-central1-d"

  grafana_admin_password = try(trimspace(file("${path.module}/secrets/grafana-admin.txt")), "admin")

  bucket_static  = "${var.prefix}-static"
  bucket_reports = "${var.prefix}-reports"
  bucket_code    = "${var.prefix}-code"

  frontend_dir   = "${path.module}/frontend"
  frontend_files = fileset(local.frontend_dir, "**")

  content_types = {
    html = "text/html; charset=utf-8"
    css  = "text/css; charset=utf-8"
    js   = "application/javascript; charset=utf-8"
    json = "application/json"
    svg  = "image/svg+xml"
    ico  = "image/x-icon"
    png  = "image/png"
    txt  = "text/plain; charset=utf-8"
  }

  # Публичное имя: sslip.io отдаёт A-запись вида 89-169-129-63.sslip.io для
  # IP балансировщика, поэтому валидный сертификат Let's Encrypt выпускается
  # без покупки домена (см. scripts/setup-https.sh).
  nlb_ip      = yandex_vpc_address.nlb.external_ipv4_address[0].address
  app_domain  = "${replace(local.nlb_ip, ".", "-")}.sslip.io"
  app_url     = "https://${local.app_domain}"

  fn_name = "${var.prefix}-pdf"

  tags = {
    project = "urfu-cookbook"
    managed = "terraform"
  }
}
