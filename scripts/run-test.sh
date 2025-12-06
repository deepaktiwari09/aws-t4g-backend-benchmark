#!/bin/bash
# Run JMeter test for a single backend
# Usage: ./scripts/run-test.sh <backend> <port>

BACKEND=${1:-nestjs}
PORT=${2:-3001}
THREADS=${THREADS:-50}
DURATION=${DURATION:-60}
JMETER_HOME="${JMETER_HOME:-/opt/jmeter}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

RESULTS_DIR="$PROJECT_DIR/testing/results/${BACKEND}_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$RESULTS_DIR"

echo "Testing $BACKEND on port $PORT"
echo "Threads: $THREADS, Duration: ${DURATION}s"

# Wait for service
echo "Waiting for service..."
until curl -s "http://localhost:$PORT/health" > /dev/null 2>&1; do
    sleep 1
done
echo "Service is ready"

# Run JMeter
if [ -f "$JMETER_HOME/bin/jmeter" ]; then
    "$JMETER_HOME/bin/jmeter" -n \
        -t "$PROJECT_DIR/testing/jmeter/test-plans/full-suite.jmx" \
        -Jhost=localhost \
        -Jport="$PORT" \
        -Jthreads="$THREADS" \
        -Jduration="$DURATION" \
        -l "$RESULTS_DIR/results.jtl" \
        -e -o "$RESULTS_DIR/report"

    echo "Results: $RESULTS_DIR/report/index.html"
else
    echo "JMeter not found. Running simple test..."

    START=$(date +%s)
    REQUESTS=0
    ERRORS=0

    while [ $(($(date +%s) - START)) -lt "$DURATION" ]; do
        if curl -s -f "http://localhost:$PORT/health" > /dev/null; then
            REQUESTS=$((REQUESTS + 1))
        else
            ERRORS=$((ERRORS + 1))
        fi
    done

    echo "Requests: $REQUESTS"
    echo "Errors: $ERRORS"
    echo "RPS: $((REQUESTS / DURATION))"
fi
