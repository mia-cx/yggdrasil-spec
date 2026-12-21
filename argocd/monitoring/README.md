# Monitoring

Open [Grafana](https://grafana.yggdrasil.mia.cx) on NetBird. Hecate's
`role-admin` includes `svc-grafana`. Private Traefik checks the Hecate session
and supplies the user ID. Grafana creates viewers. Edit the dashboard JSON
here to change the shared views.

- [Homelab](https://grafana.yggdrasil.mia.cx/d/ygg-homelab/homelab) compares the Proxmox hosts and shows cluster activity.
- [Power](https://grafana.yggdrasil.mia.cx/d/ygg-power/power) compares Athena's CPU package and RTX 3070 with Antheia's outlet. CPU and outlet energy are separate.
- [Workloads](https://grafana.yggdrasil.mia.cx/d/ygg-workloads/workloads) filters pod and volume rankings by namespace. Node graphs and Argo CD status cover the cluster.

## Wall meters

Antheia reads its Nedis WIFIP120FWT over the LAN. Every 15 seconds
[wall.py](../../hosts/monitoring/wall.py) requests a fresh measurement,
then reads the outlet status. Status alone can return cached watts.
The reader never switches the outlet. Prometheus adds the host label
to `homelab_wall_power_watts` through the existing node_exporter target.

To restore the reader on Antheia:

1. Put the Tuya device ID and local key in a root-owned, mode `0600` JSON file at `/etc/ygg-wall.json` with fields `id` and `local_key`. The key can control the outlet. Keep it out of Git and replace it after pairing again.
2. Install Debian's `python3-requests`, `python3-colorama` and `python3-cryptography`. Copy `wall.py` to `/opt/ygg-wall/` and run `python3 -m pip install --target /opt/ygg-wall --no-deps tinytuya==1.22.0`.
3. Install [ygg-wall.service](../../hosts/monitoring/ygg-wall.service) in `/etc/systemd/system/`, run `systemctl daemon-reload` and `systemctl enable --now ygg-wall`. The reader discovers the outlet by device ID on the same broadcast network. It needs no cloud login.
4. Check `/run/ygg-power/wall.prom` and the [Power dashboard](https://grafana.yggdrasil.mia.cx/d/ygg-power/power). If a read fails, systemd removes the sample and restarts the reader.

### Antheia energy

The estimate counts each recorded watt sample as 15 seconds of use. Keep
that factor in sync with the host scrape interval. The range total covers
available samples starting December 21, 2026 at 23:30 Amsterdam time.
The rolling hour line needs at least 239 of 240 samples, allowing one
missed scrape. Gaps in collection stay visible.

Tuya dots mark the end of each reported clock hour. The Tuya total sums
hours ending in the selected range. A partial range can therefore cover
different minutes on the two panels. The first eligible Tuya hour begins
December 21 at 23:00 Amsterdam time, when Antheia took over the outlet.
The repeated autumn hour is ambiguous in Tuya's local timestamps and is skipped.

To enable hourly sync on Antheia:

1. Link the plug to a Tuya Developer project with access to [hourly statistics](https://github.com/azerty9971/xtend_tuya/blob/main/docs/configure_energy_sensor_statistics.md). Confirm that `add_ele` supports hourly sums in kWh. The app's QR login alone provides device status.
2. Put the device `id`, project `key`, `secret` and TinyTuya `region` in root-owned `/etc/ygg-energy.json` (mode `0600`). Keep these credentials separate from the LAN reader.
3. Create a dedicated account with `useradd --system --user-group --no-create-home --shell /usr/sbin/nologin ygg-energy`. A static user keeps the preserved metrics directory accessible to node_exporter after the reader exits.
4. Copy [energy.py](../../hosts/monitoring/energy.py) beside `wall.py` and install the `ygg-energy.service` and `ygg-energy.timer` units in `/etc/systemd/system/`. Run `systemctl daemon-reload` and `systemctl start ygg-energy.service`. Compare a completed hour from `runuser -u ygg-node -- cat /run/ygg-energy/energy.prom` with the app.
5. Append `--collector.textfile.directory=/run/ygg-energy` to the existing `POWER` flags in `/opt/ygg-monitor/listen`. Restart `ygg-node` and run `systemctl enable --now ygg-energy.timer`.

The timer checks the last 24 completed hours at ten past each hour.
For each hour end, Grafana looks forward 24 hours for the latest report
using a negative PromQL offset. Matching the hour-end gauge to the chart
timestamp counts each hour once, even after retries. Missing hours remain
blank. Cloud failures leave the LAN reader running.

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

- Athena and Antheia use `/opt/ygg-monitor` and the unprivileged `ygg-node` system user. In `listen`, set `LISTEN` to the host's LAN IP and port 9100 and `POWER=--collector.textfile.directory=/run/ygg-power`. Restart `ygg-node` after editing.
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
