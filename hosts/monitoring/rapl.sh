#!/bin/bash
# The package counter wraps at ~65 kJ. Prometheus interprets a raw wrap
# as a reset to zero, losing energy between the last scrape and the wrap.
set -eu
zone=/sys/class/powercap/intel-rapl:0
[[ $(<"$zone/name") == package-0 ]]
max=$(<"$zone/max_energy_range_uj")
prev=$(<"$zone/energy_uj")
total=0
cd /run/ygg-power
while sleep 5; do
  current=$(<"$zone/energy_uj")
  delta=$((current - prev))
  if ((delta < 0)); then delta=$((delta + max)); fi
  total=$((total + delta))
  prev=$current
  {
    echo '# TYPE homelab_cpu_package_joules_total counter'
    printf 'homelab_cpu_package_joules_total %d.%06d\n' "$((total / 1000000))" "$((total % 1000000))"
  } > cpu.tmp
  mv cpu.tmp cpu.prom
done
