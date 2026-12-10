variable "sa_key_file" {
  description = "Путь к авторизованному ключу сервисного аккаунта sa-terraform (вне репозитория)"
  type        = string
  default     = "secrets/sa-terraform.key.json"
}

variable "cloud_id" {
  description = "ID облака"
  type        = string
  default     = "b1gg5r4b0uatg8mdnoe7"
}

variable "folder_id" {
  description = "ID каталога"
  type        = string
  default     = "b1gr4k6keo42ckgk71a8"
}

variable "zone" {
  description = "Зона доступности"
  type        = string
  default     = "ru-central1-a"
}

variable "prefix" {
  description = "Префикс имён ресурсов"
  type        = string
  default     = "urfu"
}

variable "ssh_public_key_path" {
  description = "Путь к публичному SSH-ключу для доступа к ВМ"
  type        = string
  default     = "secrets/ssh_key.pub"
}

variable "ssh_allowed_cidrs" {
  description = "Откуда разрешён SSH (лучше указать свой IP: x.x.x.x/32)"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "vm_preemptible" {
  description = "Прерываемая ВМ: дешевле в ~2 раза, но может быть остановлена облаком"
  type        = bool
  default     = true
}

variable "vm_cores" {
  description = "vCPU"
  type        = number
  default     = 2
}

variable "vm_memory_gb" {
  description = "RAM, ГБ"
  type        = number
  default     = 2
}

variable "vm_disk_type" {
  type    = string
  default = "network-hdd"
}

variable "vm_disk_gb" {
  description = "Размер загрузочного диска, ГБ"
  type        = number
  default     = 10
}

variable "app_port" {
  description = "Порт, который слушает приложение на ВМ"
  type        = number
  default     = 8080
}

variable "reports_ttl_days" {
  description = "Срок жизни PDF-отчётов в бакете, дней"
  type        = number
  default     = 30
}

variable "app_service_account" {
  description = "Сервисный аккаунт ВМ приложения (YDB, Object Storage, Cloud Functions)"
  type        = string
  default     = "sa-app"
}
