#!/usr/bin/env python3
"""
Analyze benchmark results and generate comparison report.
Usage: python scripts/analyze-results.py <results_dir>
"""

import os
import sys
import csv
import json
from pathlib import Path
from datetime import datetime

def parse_jtl(jtl_path):
    """Parse JMeter JTL results file."""
    if not os.path.exists(jtl_path):
        return None

    results = {
        'total_requests': 0,
        'errors': 0,
        'latencies': [],
        'throughput': 0
    }

    with open(jtl_path, 'r') as f:
        reader = csv.DictReader(f)
        start_time = None
        end_time = None

        for row in reader:
            results['total_requests'] += 1

            if row.get('success', 'true').lower() == 'false':
                results['errors'] += 1

            latency = int(row.get('elapsed', 0))
            results['latencies'].append(latency)

            ts = int(row.get('timeStamp', 0))
            if start_time is None or ts < start_time:
                start_time = ts
            if end_time is None or ts > end_time:
                end_time = ts

        if start_time and end_time and end_time > start_time:
            duration_sec = (end_time - start_time) / 1000
            results['throughput'] = results['total_requests'] / duration_sec

    return results

def calculate_percentiles(latencies):
    """Calculate latency percentiles."""
    if not latencies:
        return {}

    sorted_lat = sorted(latencies)
    n = len(sorted_lat)

    return {
        'p50': sorted_lat[int(n * 0.50)],
        'p90': sorted_lat[int(n * 0.90)],
        'p95': sorted_lat[int(n * 0.95)],
        'p99': sorted_lat[int(n * 0.99)] if n > 100 else sorted_lat[-1],
        'avg': sum(sorted_lat) / n,
        'min': sorted_lat[0],
        'max': sorted_lat[-1]
    }

def parse_stats(stats_path):
    """Parse Docker stats CSV."""
    if not os.path.exists(stats_path):
        return None

    stats = []
    with open(stats_path, 'r') as f:
        for line in f:
            parts = line.strip().split(',')
            if len(parts) >= 4:
                mem_str = parts[2].split('/')[0].strip()
                mem_mb = 0
                if 'MiB' in mem_str:
                    mem_mb = float(mem_str.replace('MiB', ''))
                elif 'GiB' in mem_str:
                    mem_mb = float(mem_str.replace('GiB', '')) * 1024

                cpu_str = parts[1].strip().replace('%', '')
                try:
                    cpu = float(cpu_str)
                except:
                    cpu = 0

                stats.append({'memory_mb': mem_mb, 'cpu_percent': cpu})

    return stats

def analyze_backend(backend_dir):
    """Analyze results for a single backend."""
    backend_name = os.path.basename(backend_dir)

    result = {
        'name': backend_name,
        'cold_start_ms': None,
        'memory_mb': None,
        'cpu_percent': None,
        'throughput_rps': None,
        'latency': {},
        'error_rate': 0,
        'efficiency': 0
    }

    # Parse cold start
    cold_start_path = os.path.join(backend_dir, 'cold_start.txt')
    if os.path.exists(cold_start_path):
        with open(cold_start_path, 'r') as f:
            for line in f:
                if 'time_total' in line:
                    parts = line.split()
                    if len(parts) >= 2:
                        try:
                            result['cold_start_ms'] = float(parts[1].replace('s', '')) * 1000
                        except:
                            pass

    # Parse JTL results
    jtl_path = os.path.join(backend_dir, 'results.jtl')
    jtl_data = parse_jtl(jtl_path)
    if jtl_data:
        result['throughput_rps'] = round(jtl_data['throughput'], 2)
        result['error_rate'] = round(jtl_data['errors'] / max(jtl_data['total_requests'], 1) * 100, 2)
        result['latency'] = calculate_percentiles(jtl_data['latencies'])

    # Parse simple results (fallback)
    simple_path = os.path.join(backend_dir, 'simple_results.csv')
    if os.path.exists(simple_path) and result['throughput_rps'] is None:
        with open(simple_path, 'r') as f:
            for line in f:
                if line.startswith('rps,'):
                    result['throughput_rps'] = float(line.split(',')[1])

    # Parse memory stats
    stats_path = os.path.join(backend_dir, 'stats_loaded.csv')
    stats = parse_stats(stats_path)
    if stats:
        result['memory_mb'] = round(sum(s['memory_mb'] for s in stats) / len(stats), 2)
        result['cpu_percent'] = round(sum(s['cpu_percent'] for s in stats) / len(stats), 2)

    # Calculate efficiency
    if result['throughput_rps'] and result['memory_mb'] and result['memory_mb'] > 0:
        result['efficiency'] = round(result['throughput_rps'] / result['memory_mb'], 2)

    return result

def generate_report(results_dir):
    """Generate comparison report."""
    backends = []

    for item in os.listdir(results_dir):
        item_path = os.path.join(results_dir, item)
        if os.path.isdir(item_path) and item not in ['report']:
            backend_result = analyze_backend(item_path)
            if backend_result['name']:
                backends.append(backend_result)

    # Sort by efficiency
    backends.sort(key=lambda x: x['efficiency'] or 0, reverse=True)

    # Generate markdown report
    report = f"""# Backend Benchmark Results

**Generated:** {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}
**Results Directory:** {results_dir}

## Summary Table

| Rank | Backend | Memory (MB) | Throughput (r/s) | p95 Latency (ms) | Error Rate | Efficiency |
|------|---------|-------------|------------------|------------------|------------|------------|
"""

    for i, b in enumerate(backends, 1):
        p95 = b['latency'].get('p95', 'N/A') if b['latency'] else 'N/A'
        report += f"| {i} | **{b['name']}** | {b['memory_mb'] or 'N/A'} | {b['throughput_rps'] or 'N/A'} | {p95} | {b['error_rate']}% | {b['efficiency']} |\n"

    report += f"""

## Memory Efficiency Ranking

**Formula:** Efficiency = Throughput (req/s) / Memory Usage (MB)

"""

    for i, b in enumerate(backends, 1):
        bar_len = int((b['efficiency'] or 0) * 2)
        bar = '█' * bar_len
        report += f"{i}. **{b['name']}**: {b['efficiency']} {bar}\n"

    report += """

## Detailed Results

"""

    for b in backends:
        report += f"""### {b['name']}

- **Cold Start:** {b['cold_start_ms']:.2f}ms
- **Memory Usage:** {b['memory_mb']} MB
- **CPU Usage:** {b['cpu_percent']}%
- **Throughput:** {b['throughput_rps']} req/s
- **Error Rate:** {b['error_rate']}%
- **Efficiency Score:** {b['efficiency']}

"""
        if b['latency']:
            report += f"""**Latency Distribution:**
- p50: {b['latency'].get('p50', 'N/A')}ms
- p90: {b['latency'].get('p90', 'N/A')}ms
- p95: {b['latency'].get('p95', 'N/A')}ms
- p99: {b['latency'].get('p99', 'N/A')}ms

"""

    report += """## Recommendations

Based on the benchmark results:

1. **Best Memory Efficiency:** Consider the top-ranked backend for memory-constrained environments like t4g.nano
2. **Best Raw Performance:** Look at throughput numbers for high-traffic scenarios
3. **Best Latency:** Check p95/p99 latency for latency-sensitive applications

## Notes

- All backends tested with identical 450MB memory limit
- PostgreSQL shared across all tests with 256MB limit
- Tests run sequentially to avoid resource contention
"""

    # Save report
    report_path = os.path.join(results_dir, 'RESULTS.md')
    with open(report_path, 'w') as f:
        f.write(report)

    # Save JSON
    json_path = os.path.join(results_dir, 'results.json')
    with open(json_path, 'w') as f:
        json.dump(backends, f, indent=2)

    print(f"Report generated: {report_path}")
    print(f"JSON data: {json_path}")

    return backends

if __name__ == '__main__':
    if len(sys.argv) < 2:
        print("Usage: python analyze-results.py <results_dir>")
        sys.exit(1)

    results_dir = sys.argv[1]
    if not os.path.isdir(results_dir):
        print(f"Error: {results_dir} is not a directory")
        sys.exit(1)

    generate_report(results_dir)
