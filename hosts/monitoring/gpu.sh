#!/bin/bash
set -eu
while true; do
  sample=$(nvidia-smi --query-gpu=power.draw,temperature.gpu,utilization.gpu --format=csv,noheader,nounits -i 0)
  IFS=, read -r watts temp busy <<< "$sample"
  {
    echo "homelab_gpu_power_watts $watts"
    echo "homelab_gpu_temperature_celsius $temp"
    echo "homelab_gpu_utilization_percent $busy"
  } > metrics/gpu.tmp
  mv metrics/gpu.tmp metrics/gpu.prom
  sleep 10
done
