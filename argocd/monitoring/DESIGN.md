# Grafana dashboards

Read current values first, then compare their history on a shared time axis.
The 24-column Grafana grid pairs comparable charts on desktop and stacks
them on phones. Dashboard links preserve the time window.

Use Grafana's dark theme, native type and controls. Mint identifies Athena
and violet identifies Antheia. Amber marks CPU measurements and blue marks
the GPU. Series names and units remain visible in legends. Capacity bars
show the percentage used and change from mint to amber at 80% and red at 95%.

Keep missing meter readings smaller than live measurements. Separate wall,
CPU package and GPU readings so components never double-count toward a total.
