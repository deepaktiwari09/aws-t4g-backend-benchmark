.PHONY: all build up down logs test clean help

# Default target
help:
	@echo "AWS t4g.nano Backend Benchmark Suite"
	@echo ""
	@echo "Usage:"
	@echo "  make build-all      Build all backend images"
	@echo "  make build-<name>   Build specific backend (nestjs, elysiajs, go-fiber, rust-actix, zig-zap)"
	@echo ""
	@echo "  make up-db          Start PostgreSQL only"
	@echo "  make up-<name>      Start specific backend + postgres"
	@echo "  make up-all         Start all backends + postgres"
	@echo "  make down           Stop all containers"
	@echo ""
	@echo "  make monitoring-up  Start monitoring stack (cAdvisor, Prometheus, Grafana)"
	@echo "  make monitoring-down Stop monitoring stack"
	@echo ""
	@echo "  make test-<name>    Run JMeter test against specific backend"
	@echo "  make benchmark      Run full benchmark suite"
	@echo ""
	@echo "  make logs-<name>    View logs for specific backend"
	@echo "  make stats          Show container resource usage"
	@echo "  make clean          Remove all containers and volumes"

# Build targets
build-all:
	docker compose build

build-nestjs:
	docker compose build nestjs

build-elysiajs:
	docker compose build elysiajs

build-go-fiber:
	docker compose build go-fiber

build-rust-actix:
	docker compose build rust-actix

build-zig-zap:
	docker compose build zig-zap

# Up targets
up-db:
	docker compose up -d postgres

up-nestjs: up-db
	docker compose --profile nestjs up -d

up-elysiajs: up-db
	docker compose --profile elysiajs up -d

up-go-fiber: up-db
	docker compose --profile go-fiber up -d

up-rust-actix: up-db
	docker compose --profile rust-actix up -d

up-zig-zap: up-db
	docker compose --profile zig-zap up -d

up-all: up-db
	docker compose --profile all up -d

down:
	docker compose --profile all down
	docker compose -f docker-compose.monitoring.yml down

# Monitoring
monitoring-up:
	docker compose -f docker-compose.monitoring.yml up -d

monitoring-down:
	docker compose -f docker-compose.monitoring.yml down

# Logs
logs-nestjs:
	docker compose logs -f nestjs

logs-elysiajs:
	docker compose logs -f elysiajs

logs-go-fiber:
	docker compose logs -f go-fiber

logs-rust-actix:
	docker compose logs -f rust-actix

logs-zig-zap:
	docker compose logs -f zig-zap

logs-postgres:
	docker compose logs -f postgres

# Stats
stats:
	docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}"

# Testing
test-nestjs:
	./scripts/run-test.sh nestjs 3001

test-elysiajs:
	./scripts/run-test.sh elysiajs 3002

test-go-fiber:
	./scripts/run-test.sh go-fiber 3003

test-rust-actix:
	./scripts/run-test.sh rust-actix 3004

test-zig-zap:
	./scripts/run-test.sh zig-zap 3005

benchmark:
	./scripts/benchmark.sh

# Health checks
health-nestjs:
	curl -s http://localhost:3001/health | jq

health-elysiajs:
	curl -s http://localhost:3002/health | jq

health-go-fiber:
	curl -s http://localhost:3003/health | jq

health-rust-actix:
	curl -s http://localhost:3004/health | jq

health-zig-zap:
	curl -s http://localhost:3005/health | jq

# Cleanup
clean:
	docker compose --profile all down -v
	docker compose -f docker-compose.monitoring.yml down -v
	rm -rf testing/results/*

# Database
db-reset:
	docker compose down postgres
	docker volume rm aws-t4g_pgdata || true
	docker compose up -d postgres
