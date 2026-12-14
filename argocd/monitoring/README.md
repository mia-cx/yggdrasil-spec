# Monitoring

Open [Grafana](https://grafana.yggdrasil.mia.cx) on NetBird. Hecate's
`role-admin` includes `svc-grafana`. Private Traefik checks the Hecate session
and supplies the user ID. Grafana creates viewers. Edit the dashboard JSON
here to change the shared views.

- [Homelab](https://grafana.yggdrasil.mia.cx/d/ygg-homelab/homelab) compares the Proxmox hosts and shows cluster activity.
- [Power](https://grafana.yggdrasil.mia.cx/d/ygg-power/power) compares Athena's CPU package and RTX 3070 with any connected wall meters. Energy covers recorded CPU samples in the selected range.
- [Workloads](https://grafana.yggdrasil.mia.cx/d/ygg-workloads/workloads) filters pod and volume rankings by namespace. Node graphs and Argo CD status cover the cluster.

## Wall meters

Expose one gauge per measured outlet in watts, labelled
`homelab_wall_power_watts{host="Athena"}` or
`homelab_wall_power_watts{host="Antheia"}`. Add the meter's exporter to
[prometheus.yml](prometheus.yml) and permit its address and port in
[networkpolicy.yaml](networkpolicy.yaml). Stop publishing a gauge when the
reading goes stale. A shared outlet measures the combined load and needs its
own label and panel.

## Collectors

Prometheus keeps up to 30 days or 12 GiB of blocks on a single-replica
Longhorn NVMe volume. Kubelet access uses only `get nodes/metrics`.
Prometheus accepts queries from Grafana inside the cluster. Check all nine
targets with:

```sh
kubectl -n monitoring exec deploy/prometheus -- promtool query instant http://localhost:9090 up
```

[Host units](../../hosts/monitoring) use node_exporter 1.13.1 (linux-amd64).
Each working directory contains `node_exporter`, `web.yaml`, `client.crt`,
`server.crt` and `server.key`. Keep private keys readable only by the service
and the owner.

- Athena and Antheia use `/opt/ygg-monitor` and the unprivileged `ygg-node` system user. The `listen` file sets `LISTEN` to the host's LAN IP and port 9100. Set `POWER=` on Antheia and `POWER=--collector.textfile.directory=/run/ygg-power` on Athena.
- Athena runs `ygg-power.service` with `rapl.sh` to read the root-only counter every five seconds and account for wraps. Only the accumulated energy reaches node_exporter.
- Hephaestus owns the GPU through PCI passthrough. Its lingering user services `ygg-gpu` and `ygg-guest` run from `~/.local/share/ygg-monitor` with `gpu.sh`, `nvidia-smi` and a writable `metrics/` directory.

## Secrets and renewal

The `monitoring` namespace needs two out-of-band Secrets. `grafana` holds
`secret-key`, a random 32-byte value encoded as hex. `scrape-tls` holds the
Prometheus client pair (`client.crt`, `client.key`) and `servers.crt`, the
concatenated public exporter certificates.

Renew the pinned self-signed certificates before 14 December 2029. Each
exporter gets a distinct serverAuth certificate with its LAN IP as a SAN.
Copy only the public clientAuth certificate to exporters. During rotation
trust both sets of public certificates, replace the key pairs, restart
the services, verify `up`, then remove the old certificates from trust.
cert-manager renews Grafana's browser certificate separately.

NetBird policy `grafana` grants `svc-grafana` TCP 443 to `res-grafana`.
Distribute the exact DNS zone `grafana.yggdrasil.mia.cx` to `svc-grafana`
with an apex A record for `10.43.0.156` and search disabled.
