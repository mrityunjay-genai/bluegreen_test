# Shortcuts. On Windows, the README lists the same commands in PowerShell form.

.PHONY: install test run docker up down obs obs-load obs-down tf-init tf-apply tf-output destroy

install:          ## Install everything needed to develop and test
	pip install -r requirements-dev.txt

test:             ## Run the automated tests
	pytest -v

run:              ## Run the app locally on http://localhost:8000
	uvicorn app.main:app --reload --port 8000

docker:           ## Build the Docker image
	docker build -t bluegreen:local .

up:               ## Run the app in Docker
	docker compose up --build

down:
	docker compose down

obs:              ## App + Prometheus + Grafana + Loki + Alertmanager (MONITORING.md)
	docker compose --profile obs up --build

obs-load:         ## Same, plus fake traffic so the graphs move
	docker compose --profile obs --profile load up --build

obs-down:         ## Stop everything, including the monitoring stack
	docker compose --profile obs --profile load --profile green down

tf-init:
	cd terraform && terraform init

tf-apply:
	cd terraform && terraform apply -auto-approve

tf-output:
	cd terraform && terraform output

destroy:          ## Delete everything from AWS
	cd terraform && terraform destroy -auto-approve
