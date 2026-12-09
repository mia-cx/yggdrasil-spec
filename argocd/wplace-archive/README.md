# wplace-archive

Archives every Wplace tile in two shards and publishes the timelapse to the R2 bucket
`wplace-timelapse`. The archiver lives in [mia-cx/Caelestis](https://github.com/mia-cx/Caelestis/tree/feat/wplace-timelapse/tools/wplace-archive)
under `tools/wplace-archive`; its image is `ghcr.io/mia-cx/wplace-archive`, pinned here by digest.

## Egress: a routed /64 per pod

Wplace limits tile requests per source address, so each shard sends from 64 addresses at
20 req/s each. Every shard pod gets a whole /64 out of the home /56, routed to it by OPNsense:

- `network.yaml` gives each pod a second interface, `net1`: a macvlan on the node's `ens18` with
  a fixed MAC. The pod's link-local address follows from that MAC, so OPNsense can route to it
  whichever node the pod runs on.
- The pod's `egress` sidecar (`wpa-pod-egress`) reads the LAN /64 from the router's adverts, cuts
  it to the delegated /56 and adds the pod's `SUBNET_ID`. It routes that /64 to loopback and
  writes it to `/run/egress/prefix`; the archiver starts from it.
- When DELTA delegates a new /56, the sidecar moves to the new /64 within 30 seconds and the
  archiver's liveness probe restarts it on the new one. Nothing in Git names the prefix.

| Shard | `SUBNET_ID` | MAC                 | OPNsense route (LAN)                             |
| ----- | ----------- | ------------------- | ------------------------------------------------ |
| 0     | `10`        | `02:00:00:00:00:10` | `<delegated /56>:10::/64` via `fe80::ff:fe00:10` |
| 1     | `11`        | `02:00:00:00:00:11` | `<delegated /56>:11::/64` via `fe80::ff:fe00:11` |

OPNsense's `routed64` plugin hook (`/usr/local/etc/inc/plugins.inc.d/routed64.inc`) installs
these routes for every ID from `10` to `1f` whenever the delegated prefix changes. The LAN rule
`routed64` passes IPv6 from any source, since OPNsense aliases can't follow a /56. The hook's
off-box copy, with restore steps, is `~/.config/yggdrasil/opnsense/routed64.inc` on Pegasus.

Proxmox's MAC filter would drop the pods' MACs, but it applies only while the datacenter
firewall is on; it is off. Set `macfilter: 0` on the node VMs before turning it on.

## Adding a shard

`[shard] count` in `config.yaml` is a power of two, so the next step is four shards. Copy a
StatefulSet in `shards.yaml` with the next index, `SUBNET_ID`, MAC and `subPath`, and create its
directory on the media pool (below). OPNsense already routes IDs `10` to `1f`.

## Storage

Everything lives on the media pool at `/mnt/media/wplace-archive`: `shard-<k>/` per shard (store
and timelapse) and `merge/` for wpa-merge. Create a new shard's directory with mode `0777` before
its first start; kubelet would otherwise create it owned by root.

## Merge

The `merge` CronJob builds levels 7–11 and the root manifest from the shards' uploads every six
hours. It stays suspended until wpa-merge streams its pages: a whole-canvas merge holds about
11 GiB of pages in memory today.

## Provisioning

1. Create the R2 API token for `wplace-timelapse` (Object Read & Write) and the Secret:

   ```sh
   kubectl -n wplace-archive create secret generic wplace-archive-r2 \
     --from-literal=R2_ACCESS_KEY_ID=… --from-literal=R2_SECRET_ACCESS_KEY=…
   ```

2. On an OPNsense reinstall, restore the `routed64` hook file: config backups carry the rule,
   but not the hook.

## Multus

`argocd/_apps/multus.yaml` installs Multus with the k3s paths from the
[k3s guide](https://docs.k3s.io/networking/multus-ipams). Its DaemonSet wraps flannel's CNI
config on every node and installs the reference CNI plugins into `/var/lib/rancher/k3s/data/cni`.
The Application never prunes: removing Multus leaves `00-multus.conflist` on the nodes, and new
pods fail until it is deleted from `/var/lib/rancher/k3s/agent/etc/cni/net.d` on each node.
