# Serverless YDB: рецепты, меню на неделю, отчёты

resource "yandex_ydb_database_serverless" "main" {
  name                = "${var.prefix}-db"
  description         = "Данные проекта «Кухня на неделю»"
  deletion_protection = false
  labels              = local.tags

  serverless_database {
    enable_throttling_rcu_limit = false
    storage_size_limit          = 10
    provisioned_rcu_limit       = 10
    throttling_rcu_limit        = 50
  }
}

resource "yandex_ydb_table" "recipes" {
  connection_string = yandex_ydb_database_serverless.main.ydb_full_endpoint
  path              = "recipes"

  column {
    name = "id"
    type = "Utf8"
  }
  column {
    name = "title"
    type = "Utf8"
  }
  column {
    name = "payload"
    type = "Json"
  }
  column {
    name = "created_at"
    type = "Timestamp"
  }

  primary_key = ["id"]
}

resource "yandex_ydb_table" "menus" {
  connection_string = yandex_ydb_database_serverless.main.ydb_full_endpoint
  path              = "menus"

  column {
    name = "week"
    type = "Utf8"
  }
  column {
    name = "payload"
    type = "Json"
  }
  column {
    name = "updated_at"
    type = "Timestamp"
  }

  primary_key = ["week"]
}

resource "yandex_ydb_table" "alerts" {
  connection_string = yandex_ydb_database_serverless.main.ydb_full_endpoint
  path              = "alerts"

  column {
    name = "id"
    type = "Utf8"
  }
  column {
    name = "name"
    type = "Utf8"
  }
  column {
    name = "status"
    type = "Utf8"
  }
  column {
    name = "summary"
    type = "Utf8"
  }
  column {
    name = "created_at"
    type = "Timestamp"
  }

  primary_key = ["id"]
}

resource "yandex_ydb_table" "reports" {
  connection_string = yandex_ydb_database_serverless.main.ydb_full_endpoint
  path              = "reports"

  column {
    name = "id"
    type = "Utf8"
  }
  column {
    name = "week"
    type = "Utf8"
  }
  column {
    name = "url"
    type = "Utf8"
  }
  column {
    name = "created_at"
    type = "Timestamp"
  }

  primary_key = ["id"]
}
