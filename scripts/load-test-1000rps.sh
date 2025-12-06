#!/bin/bash
# High-throughput load test targeting 1000 req/s
# Usage: ./load-test-1000rps.sh <port> <backend_name>

PORT=${1:-3001}
NAME=${2:-"backend"}
DURATION=20
WORKERS=100

echo "============================================"
echo "  1000 RPS Load Test: $NAME (port $PORT)"
echo "============================================"
echo ""

# Verify backend is up
if ! curl -s "http://localhost:$PORT/health" > /dev/null; then
    echo "ERROR: Backend not responding on port $PORT"
    exit 1
fi

echo "Baseline stats:"
docker stats --no-stream --format "CPU: {{.CPUPerc}} | MEM: {{.MemUsage}} ({{.MemPerc}})" | grep -i "$NAME" || docker stats --no-stream --format "{{.Name}}: CPU={{.CPUPerc}} MEM={{.MemUsage}}"

echo ""
echo "Starting $WORKERS parallel workers for ${DURATION}s..."
echo "Target: 1000 req/s"
echo ""

# Create temp file for results
RESULTS_FILE=$(mktemp)

START=$(date +%s)

# Launch workers
for w in $(seq 1 $WORKERS); do
    (
        count=0
        errors=0
        while [ $(($(date +%s) - START)) -lt $DURATION ]; do
            # Simple health endpoint for max throughput
            if curl -s -f -m 1 "http://localhost:$PORT/health" > /dev/null 2>&1; then
                count=$((count + 1))
            else
                errors=$((errors + 1))
            fi
        done
        echo "$count $errors"
    ) >> "$RESULTS_FILE" &
done

# Monitor while running
echo "Time | CPU% | Memory | Mem%"
echo "-----|------|--------|-----"

for i in 1 2 3 4; do
    sleep 5
    STATS=$(docker stats --no-stream --format "{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}" benchmark-$NAME 2>/dev/null || echo "N/A")
    echo "$((i*5))s   | $STATS"
done

# Wait for all workers
wait

# Calculate results
TOTAL_REQ=0
TOTAL_ERR=0
while read req err; do
    TOTAL_REQ=$((TOTAL_REQ + req))
    TOTAL_ERR=$((TOTAL_ERR + err))
done < "$RESULTS_FILE"

RPS=$((TOTAL_REQ / DURATION))
ERROR_RATE=0
if [ $((TOTAL_REQ + TOTAL_ERR)) -gt 0 ]; then
    ERROR_RATE=$((TOTAL_ERR * 100 / (TOTAL_REQ + TOTAL_ERR)))
fi

rm "$RESULTS_FILE"

echo ""
echo "============================================"
echo "  RESULTS: $NAME"
echo "============================================"
echo "Total Requests:  $TOTAL_REQ"
echo "Total Errors:    $TOTAL_ERR"
echo "Duration:        ${DURATION}s"
echo "Throughput:      $RPS req/s"
echo "Error Rate:      ${ERROR_RATE}%"
echo ""

if [ $RPS -ge 1000 ]; then
    echo "✅ PASSED: Can handle 1000+ req/s ($RPS rps)"
else
    echo "❌ FAILED: Only $RPS req/s (target: 1000)"
fi

echo ""
echo "Final stats:"
docker stats --no-stream --format "CPU: {{.CPUPerc}} | MEM: {{.MemUsage}} ({{.MemPerc}})" benchmark-$NAME 2>/dev/null
echo ""
