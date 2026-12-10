terraform {
  # State хранится в Object Storage, ключи доступа — в backend.hcl (см. README).
  # backend.hcl создаётся скриптом `make backend-hcl` из secrets/tfstate.key.txt и в git не попадает.
  backend "s3" {
    endpoints = {
      s3 = "https://storage.yandexcloud.net"
    }
    bucket                      = "urfu-tfstate-8mdnoe7"
    key                         = "infra/terraform.tfstate"
    region                      = "ru-central1"
    skip_region_validation      = true
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
  }
}
