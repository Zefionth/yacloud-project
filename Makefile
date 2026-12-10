SHELL := /bin/bash

DEPLOY_IPS ?= $(shell terraform output -json app_nodes 2>/dev/null | python -c "import json,sys; d=json.load(sys.stdin); print(' '.join(v['external'] for v in d.values()))" 2>/dev/null)
FIRST_IP   ?= $(shell terraform output -json app_nodes 2>/dev/null | python -c "import json,sys; print(next(iter(json.load(sys.stdin).values()))['external'])" 2>/dev/null)
SSH_KEY    ?= secrets/ssh_key
APP_USER   ?= ubuntu
APP_DIR    ?= /opt/urfu
BASE_URL   ?= $(shell terraform output -raw app_url 2>/dev/null)
FUNCTION_ID ?= $(shell terraform output -raw function_id 2>/dev/null)

.PHONY: help init backend build plan apply destroy deploy deploy-function logs ssh health pdf api-smoke seed monitoring grafana

help:
	@echo "make init            — backend.hcl (из secrets/tfstate.key.txt) + terraform init"
	@echo "make build           — зависимости Cloud Function (vendor) + шрифт"
	@echo "make plan|apply      — terraform plan/apply (включая build)"
	@echo "make deploy-function — пересобрать и опубликовать новую версию функции"
	@echo "make seed            — демо-рецепты и меню на текущую неделю"
	@echo "make health|api-smoke|pdf — проверки через NLB"
	@echo "make monitoring      — Prometheus+Grafana, дашборд и алерты на ВМ"
	@echo "make grafana         — проверить Grafana через NLB"
	@echo "make logs|ssh        — отладка ВМ (make ssh HOST=<ip>)"
	@echo "make destroy         — снести инфраструктуру"

backend:
	node scripts/make-backend-hcl.js

init: backend
	terraform init -reconfigure -backend-config=backend.hcl

build:
	bash scripts/build-function.sh

plan: build
	terraform plan -out=tfplan

apply: build
	terraform apply tfplan

deploy: ## залить app/ и frontend/ на обе ВМ и перезапустить сервис
	bash scripts/deploy.sh

deploy-function: build
	terraform apply -auto-approve
	bash scripts/deploy-function.sh

seed:
	BASE_URL=$(BASE_URL) bash scripts/seed.sh

logs:
	ssh -i $(SSH_KEY) $(APP_USER)@$(or $(HOST),$(FIRST_IP)) "sudo journalctl -u urfu-app -n 100 --no-pager"

ssh:
	ssh -i $(SSH_KEY) $(APP_USER)@$(or $(HOST),$(FIRST_IP))

health:
	curl -sf $(BASE_URL)/api/health && echo

api-smoke:
	curl -sf $(BASE_URL)/api/recipes | head -c 300; echo

pdf:
	curl -sf -X POST $(BASE_URL)/api/menu/$(shell date +%G-W%V)/purchases \
	  -H 'Content-Type: application/json' -d '{}' ; echo


monitoring: ## Залить Prometheus+Grafana и дашборд/алерты на ВМ
	ssh -i $(SSH_KEY) $(APP_USER)@$(VM_IP) "rm -rf /tmp/urfu-monitoring && mkdir -p /tmp/urfu-monitoring"
	scp -q -r monitoring scripts/install-monitoring.sh $(APP_USER)@$(VM_IP):/tmp/urfu-monitoring/ \
	  && scp -q secrets/grafana-admin.txt $(APP_USER)@$(VM_IP):/tmp/urfu-monitoring/grafana-admin.txt \
	  && ssh -i $(SSH_KEY) $(APP_USER)@$(VM_IP) "sudo bash /tmp/urfu-monitoring/install-monitoring.sh"

grafana: ## Проверить Grafana и алерты
	curl -sf http://$$(terraform output -raw nlb_public_ip):3000/api/health; echo
	curl -sf "http://$$(terraform output -raw nlb_public_ip):3000/api/search?type=dash-db" -u admin:$$(cat secrets/grafana-admin.txt) | head -c 300; echo

destroy:
	terraform destroy
