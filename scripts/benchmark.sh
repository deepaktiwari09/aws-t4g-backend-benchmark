#!/bin/bash
set -e

# AWS t4g.nano Backend Benchmark Suite
# Run: ./scripts/benchmark.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_DIR"

# Configuration
BACKENDS=("nestjs" "elysiajs" "go-fiber" "rust-actix" "zig-zap")
PORTS=(3001 3002 3003 3004 3005)
THREADS="${THREADS:-50}"
DURATION="${DURATION:-300}"
RAMPUP="${RAMPUP:-30}"
JMETER_HOME="${JMETER_HOME:-/opt/jmeter}"
RESULTS_DIR="$PROJECT_DIR/testing/results/$(date +%Y%m%d_%H%M%S)"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $1"; }
success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

mkdir -p "$RESULTS_DIR"

# Check JMeter
if [ ! -f "$JMETER_HOME/bin/jmeter" ]; then
    warn "JMeter not found at $JMETER_HOME"
    warn "Set JMETER_HOME env var or install JMeter"
    SKIP_JMETER=true
fi

wait_for_service() {
    local port=$1
    local max_wait=60
    local waited=0

    while ! curl -s "http://localhost:$port/health" > /dev/null 2>&1; do
        sleep 1
        waited=$((waited + 1))
        if [ $waited -ge $max_wait ]; then
            error "Service on port $port not ready after ${max_wait}s"
            return 1
        fi
    done
    return 0
}

measure_cold_start() {
    local port=$1
    local output_file=$2

    # Measure cold start with curl timing
    curl -w "@$PROJECT_DIR/scripts/curl-format.txt" \
         -s -o /dev/null \
         "http://localhost:$port/health" > "$output_file" 2>&1
}

collect_stats() {
    local backend=$1
    local output_file=$2

    docker stats --no-stream --format \
        "{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}},{{.NetIO}},{{.PIDs}}" \
        | grep "$backend" >> "$output_file"
}

run_test() {
    local backend=$1
    local port=$2

    log "=== Testing $backend on port $port ==="

    local backend_dir="$RESULTS_DIR/$backend"
    mkdir -p "$backend_dir"

    # Start backend
    log "Starting $backend..."
    docker compose --profile "$backend" up -d

    if ! wait_for_service "$port"; then
        error "Failed to start $backend"
        return 1
    fi
    success "$backend is ready"

    # Measure cold start
    log "Measuring cold start..."
    measure_cold_start "$port" "$backend_dir/cold_start.txt"

    # Warm up
    log "Warming up (30s)..."
    for i in {1..30}; do
        curl -s "http://localhost:$port/health" > /dev/null
        curl -s "http://localhost:$port/users?limit=10" > /dev/null
        sleep 1
    done

    # Collect baseline stats
    log "Collecting baseline memory stats..."
    collect_stats "$backend" "$backend_dir/stats_baseline.csv"

    # Run JMeter test if available
    if [ -z "$SKIP_JMETER" ]; then
        log "Running JMeter test (${DURATION}s)..."

        "$JMETER_HOME/bin/jmeter" -n \
            -t "$PROJECT_DIR/testing/jmeter/test-plans/full-suite.jmx" \
            -Jhost=localhost \
            -Jport="$port" \
            -Jthreads="$THREADS" \
            -Jduration="$DURATION" \
            -Jrampup="$RAMPUP" \
            -l "$backend_dir/results.jtl" \
            -e -o "$backend_dir/report"

        success "JMeter test completed"
    else
        # Simple load test without JMeter
        log "Running simple load test (60s)..."

        local start_time=$(date +%s)
        local requests=0
        local errors=0

        while [ $(($(date +%s) - start_time)) -lt 60 ]; do
            for endpoint in "/health" "/users?limit=10" "/posts?limit=10" "/json/large"; do
                if curl -s -f "http://localhost:$port$endpoint" > /dev/null 2>&1; then
                    requests=$((requests + 1))
                else
                    errors=$((errors + 1))
                fi
            done
        done

        echo "requests,$requests" > "$backend_dir/simple_results.csv"
        echo "errors,$errors" >> "$backend_dir/simple_results.csv"
        echo "rps,$((requests / 60))" >> "$backend_dir/simple_results.csv"

        success "Simple test: $requests requests, $errors errors, ~$((requests / 60)) req/s"
    fi

    # Collect stats during load
    log "Collecting loaded stats..."
    for i in {1..5}; do
        collect_stats "$backend" "$backend_dir/stats_loaded.csv"
        sleep 2
    done

    # Stop backend
    log "Stopping $backend..."
    docker compose stop "$backend"

    success "$backend test completed"
    echo ""
}

# Create curl timing format file
cat > "$PROJECT_DIR/scripts/curl-format.txt" << 'EOF'
time_namelookup:  %{time_namelookup}s\n
time_connect:     %{time_connect}s\n
time_appconnect:  %{time_appconnect}s\n
time_pretransfer: %{time_pretransfer}s\n
time_redirect:    %{time_redirect}s\n
time_starttransfer: %{time_starttransfer}s\n
time_total:       %{time_total}s\n
EOF

# Main execution
echo ""
echo "========================================"
echo "  AWS t4g.nano Backend Benchmark Suite  "
echo "========================================"
echo ""
echo "Configuration:"
echo "  Threads: $THREADS"
echo "  Duration: ${DURATION}s"
echo "  Ramp-up: ${RAMPUP}s"
echo "  Results: $RESULTS_DIR"
echo ""

# Start PostgreSQL
log "Starting PostgreSQL..."
docker compose up -d postgres
sleep 5

if ! docker compose exec -T postgres pg_isready -U bench -d benchmark > /dev/null 2>&1; then
    log "Waiting for PostgreSQL..."
    sleep 10
fi
success "PostgreSQL is ready"

# Run tests for each backend
for i in "${!BACKENDS[@]}"; do
    run_test "${BACKENDS[$i]}" "${PORTS[$i]}" || warn "Test failed for ${BACKENDS[$i]}"
done

# Generate summary
log "Generating summary..."

cat > "$RESULTS_DIR/summary.md" << EOF
# Backend Benchmark Summary

**Date:** $(date)
**Configuration:**
- Threads: $THREADS
- Duration: ${DURATION}s
- Memory Limit: 450MB

## Results

| Backend | Cold Start | Avg Memory | Max Memory | Throughput |
|---------|------------|------------|------------|------------|
EOF

for backend in "${BACKENDS[@]}"; do
    backend_dir="$RESULTS_DIR/$backend"
    if [ -d "$backend_dir" ]; then
        cold_start=$(grep "time_total" "$backend_dir/cold_start.txt" 2>/dev/null | awk '{print $2}' || echo "N/A")

        if [ -f "$backend_dir/stats_loaded.csv" ]; then
            avg_mem=$(awk -F',' '{print $3}' "$backend_dir/stats_loaded.csv" | head -1 || echo "N/A")
        else
            avg_mem="N/A"
        fi

        if [ -f "$backend_dir/simple_results.csv" ]; then
            throughput=$(grep "rps" "$backend_dir/simple_results.csv" | cut -d',' -f2 || echo "N/A")
        else
            throughput="See JMeter report"
        fi

        echo "| $backend | $cold_start | $avg_mem | - | $throughput |" >> "$RESULTS_DIR/summary.md"
    fi
done

cat >> "$RESULTS_DIR/summary.md" << EOF

## Memory Efficiency

Memory Efficiency = Throughput (req/s) / Memory Usage (MB)

| Backend | Efficiency Score |
|---------|------------------|
EOF

success "Benchmark complete!"
echo ""
echo "Results saved to: $RESULTS_DIR"
echo "View summary: cat $RESULTS_DIR/summary.md"

# Cleanup
docker compose --profile all down
