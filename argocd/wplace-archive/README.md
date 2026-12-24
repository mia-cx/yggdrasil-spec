# wplace-archive

Archives every Wplace tile in two shards and publishes the timelapse to the R2 bucket
`wplace-timelapse`. The archiver and its Helm chart live in [mia-cx/Caelestis](https://github.com/mia-cx/Caelestis/tree/feat/wplace-timelapse/tools/wplace-archive)
under `tools/wplace-archive`. `argocd/_apps/wplace-archive.yaml` pins the chart's commit, and
`values.yaml` here pins the image `ghcr.io/mia-cx/wplace-archive` by digest and sets the shard
count, storage and R2 endpoint. `storage.yaml` holds the NFS volume the retired merge job
used; it goes once the old merge state is no longer needed. `watch.yaml` runs the Wplace
watcher, which sends an ntfy push when a new wplace.live build looks like event preparation;
its header lists the Secret it needs.

## Egress: a routed /64 per pod

Wplace limits tile requests per source address, so each shard can send from 512 addresses at
20 req/s each, 10240 req/s. Only the first snapshot uses all of it. After that, each tile is
polled about once per gap it has shown between changes, and while it is being painted, again
about as soon after a poll as it was last painted before it. No painted tile goes unchecked
longer than 6 hours (`archive.maxPollInterval`, the publish cycle), which costs each shard
about its painted tiles divided by 6 hours. The status line's `req/change` shows what it all
costs. Every shard pod gets a whole /64 out of the home /56, routed to it by OPNsense:

- The chart's NetworkAttachmentDefinition gives each pod a second interface, `net1`: a macvlan on the node's `ens18` with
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

The leaderboard recorder (`leaderboards` in `values.yaml`) is a pod of its own with `SUBNET_ID`
`1f`, MAC `02:00:00:00:00:1f` and `<delegated /56>:1f::/64` via `fe80::ff:fe00:1f`. It sends from
16 addresses at 4.5 req/s each, and keeps its records on the `leaderboards` volume. Its image has
its own digest, so updating it doesn't restart the shards.

OPNsense's `routed64` plugin hook (`/usr/local/etc/inc/plugins.inc.d/routed64.inc`) installs
these routes for every ID from `10` to `1f` whenever the delegated prefix changes. The LAN rule
`routed64` passes IPv6 from any source, since OPNsense aliases can't follow a /56. The hook's
off-box copy, with restore steps, is `~/.config/yggdrasil/opnsense/routed64.inc` on Pegasus.

Proxmox's MAC filter would drop the pods' MACs, but it applies only while the datacenter
firewall is on; it is off. Set `macfilter: 0` on the node VMs before turning it on.

## Scheduling and adding shards

The shards only capture. One `encoder` pod encodes every shard's captures in parallel, on 8
threads (`encoder.threads`), and publishes them as one archive. It mounts each shard's volume
and its own (`encoder.storage`, for the levels above the shards' and the archive's manifest),
and a
ReadWriteOnce volume mounts only on the node it's attached to. So `nodeSelector` pins the
shards and the encoder to olympus-1, which holds the `longhorn-nvme` volumes and has the
fastest CPU.

`shards` in `values.yaml` is a power of two up to 16, so the next step is four. The chart gives
shard k its index, `SUBNET_ID` `1k` and MAC `02:00:00:00:00:1k`. OPNsense already routes IDs
`10` to `1f`, and each shard claims its own hot volume.

## Start, storage and the publish cycle

- **Start:** a fresh shard first sends `HEAD` for every tile it owns, to learn which are painted
  and when each last changed, without downloading any. Then it downloads only the painted
  tiles, most recently changed first, so the first keyframe is as close to one moment as it
  can be. The timelapse starts there.
- **Hot, per shard:** a 60 Gi `longhorn-nvme` volume at `/data`: recent captures as Wplace
  serves them, the journal, learned state, and each timelapse page's last segment. These are
  many small files, which the HDD NAS writes about ten times slower than a local disk. The
  volumes live on olympus-1's NVMe disk.
- **Every 5 minutes** the encoder encodes each shard's new captures into that shard's levels
  0–6, at most 25,000 revisions per run (`publish.maxRevisions`), so a fresh snapshot drains
  in batches. The shard then deletes the captures encoded. Level 0 of the timelapse is a
  lossless record of every change, so the captures aren't kept.
- **Every 6 hours** (`publish.every`) one publish step builds levels 7–11 from the shards'
  level-6 pages, sets the archive's one clock (its end is the earliest point every shard has
  encoded to), and uploads what changed to R2 as packs of at most 32 MiB plus one manifest
  (timelapse format 4), then deletes the uploaded segments, except each page's last, which
  the next encode continues. A segment's keyframe goes up once; each later publish sends only
  the events added since, as another zstd frame. A failed publish backs off instead of
  retrying every encode round.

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
