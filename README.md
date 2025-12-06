# AWS t4g.nano Backend Performance Benchmark

Compare backend frameworks on AWS t4g.nano (ARM64, 2vCPU, 512MB RAM).

## Frameworks Tested

| Framework | Language | Port |
|-----------|----------|------|
| NestJS (Fastify) | Node.js | 3001 |
| ElysiaJS | Bun | 3002 |
| Go Fiber | Go | 3003 |
| Rust Actix-web | Rust | 3004 |
| Zig Zap | Zig | 3005 |

## Quick Start

```bash
# Start PostgreSQL
make up-db

# Build and test individual backend
make build-nestjs
make up-nestjs
make health-nestjs

# Run full benchmark
make benchmark
```

## Project Structure

```
├── backends/          # Backend implementations
│   ├── nestjs/
│   ├── elysiajs/
│   ├── go-fiber/
│   ├── rust-actix/
│   └── zig-zap/
├── database/          # PostgreSQL schema & config
├── testing/           # JMeter test plans
├── monitoring/        # Prometheus + Grafana
└── scripts/           # Benchmark automation
```

## API Endpoints

All backends implement identical REST APIs:

```
GET  /health              Health check
GET  /ping                Simple ping

GET  /cpu/fibonacci/:n    CPU-bound (fibonacci)
GET  /cpu/hash            SHA-256 x1000 iterations
POST /cpu/sort            Sort 10K integers

GET  /users               List users (paginated)
GET  /users/:id           Get user
POST /users               Create user
PUT  /users/:id           Update user
DELETE /users/:id         Delete user

GET  /posts               List posts with joins
GET  /posts/:id           Post with comments
POST /posts               Create post

POST /json/echo           Echo JSON
POST /json/transform      Transform JSON
GET  /json/large          ~100KB JSON response

GET  /concurrent/parallel 5 parallel DB queries
GET  /concurrent/mixed    DB + CPU operations
```

## Running Benchmarks

### Prerequisites

- Docker & Docker Compose
- JMeter (optional, for full benchmarks)
- curl

### Full Benchmark Suite

```bash
# Run all backends sequentially
./scripts/benchmark.sh

# Results saved to testing/results/<timestamp>/
```

### Individual Backend Test

```bash
# Start backend
make up-nestjs

# Run test
make test-nestjs

# Or with custom params
THREADS=100 DURATION=60 ./scripts/run-test.sh nestjs 3001
```

### Monitoring

```bash
# Start monitoring stack
make monitoring-up

# Access:
# - Grafana: http://localhost:3000 (admin/admin)
# - Prometheus: http://localhost:9090
# - cAdvisor: http://localhost:8080
```

## Resource Limits

Configured to match t4g.nano constraints:

- **Backend containers:** 450MB RAM, 2 CPU
- **PostgreSQL:** 256MB RAM
- **Connection pool:** 20 connections

## Primary Success Metric

**Memory Efficiency** = Throughput (req/s) / Memory Usage (MB)

Higher is better - measures performance per MB of RAM.

## Test Methodology

1. **Cold Start** - Single request, measure init time
2. **Warm-up** - 30s stabilization
3. **Ramp-up** - 30s gradual load increase
4. **Steady State** - 5min primary measurement
5. **Stress** - Find breaking point

## Commands

```bash
make help           # Show all commands
make build-all      # Build all backends
make up-all         # Start all backends
make stats          # Show container stats
make clean          # Remove containers & volumes
```

## Deploying to AWS t4g.nano

```bash
# On t4g.nano instance
git clone <repo> && cd AWS-t4g

# Build for ARM64
docker compose build

# Run PostgreSQL + one backend
docker compose up -d postgres
docker compose --profile go-fiber up -d

# Monitor
docker stats
```

## License

MIT
