SHELL := /bin/bash

VM_IP      ?= $(shell terraform output -raw vm_external_ip 2>/dev/null)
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
	@echo "make deploy          — app/ + frontend/ → ВМ, рестарт сервиса, healthcheck"
	@echo "make deploy-function — пересобрать и опубликовать новую версию функции"
	@echo "make seed            — демо-рецепты и меню на текущую неделю"
	@echo "make health|api-smoke|pdf — проверки через NLB"
	@echo "make monitoring      — Prometheus+Grafana, дашборд и алерты на ВМ"
	@echo "make grafana         — проверить Grafana через NLB"
	@echo "make logs|ssh        — отладка ВМ"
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

deploy:
	test -n "$(VM_IP)" || (echo "VM_IP пуст — сначала make apply"; exit 1)
	tar czf - -C app . | ssh -i $(SSH_KEY) -o StrictHostKeyChecking=no $(APP_USER)@$(VM_IP) \
	  "tar xzf - -C $(APP_DIR) --exclude='__pycache__' && rm -rf $(APP_DIR)/__pycache__"
	tar czf - -C frontend . | ssh -i $(SSH_KEY) -o StrictHostKeyChecking=no $(APP_USER)@$(VM_IP) \
	  "tar xzf - -C $(APP_DIR)"
	ssh -i $(SSH_KEY) -o StrictHostKeyChecking=no $(APP_USER)@$(VM_IP) \
	  "sudo systemctl restart urfu-app && sleep 3 && systemctl is-active urfu-app && curl -sf localhost:8080/api/health"

deploy-function: build
	terraform apply -auto-approve
	bash scripts/deploy-function.sh

seed:
	BASE_URL=$(BASE_URL) bash scripts/seed.sh

logs:
	ssh -i $(SSH_KEY) $(APP_USER)@$(VM_IP) "sudo journalctl -u urfu-app -n 100 --no-pager"

ssh:
	ssh -i $(SSH_KEY) $(APP_USER)@$(VM_IP)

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
