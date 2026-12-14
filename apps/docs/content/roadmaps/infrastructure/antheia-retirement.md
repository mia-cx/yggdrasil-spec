---
title: Antheia retirement
---

# Antheia retirement

Antheia (Supermicro X8STi, Xeon X5650, 10.0.1.8) is retired. Its five data drives move into Athena unchanged, its boot SSD moves too as spare storage, and the storage LXC that serves them moves with its identity, so every NFS client keeps working without a config change. The rest of Antheia is a second K3s node (`hydra-olympus-2`), which leaves the cluster.

The reason is power. Antheia has no power sensors; its draw is estimated at roughly 150 W at the wall, of which about 25 W is the drives that keep running in Athena.

## What moves

| Drive                     | Serial             | Filesystem UUID                        | Mount point      |
| ------------------------- | ------------------ | -------------------------------------- | ---------------- |
| WD80EDAZ 8 TB             | `VGH550TG`         | `4094f7cd-c359-450b-87fe-15bc337f1bf7` | `/mnt/sda1`      |
| WD80EDAZ 8 TB             | `VGGWSKXG`         | `22aab265-0492-40f2-9590-d344c2c28fda` | `/mnt/sdb1`      |
| WD80EDAZ 8 TB             | `VGH4WU1G`         | `c0bb08f3-a6c7-4a6c-8499-25da735d111c` | `/mnt/sdc1`      |
| WD80EDAZ 8 TB             | `VGGWUULG`         | `4892b114-5eeb-40d6-b01d-b8aa0d25991d` | `/mnt/sdd1`      |
| ST4000DM004 4 TB (SMR)    | `ZFN0WK44`         | `39c4a4ee-8905-4d89-8953-3d470e27585d` | `/mnt/downloads` |
| Kingston UV400 120 GB SSD | `50026B776A06A590` | wiped on Athena                        | `/mnt/ssd`       |

Athena's ProArt X670E-Creator WIFI has four SATA ports, so the other two drives need an ASM1166 SATA controller. Either the PCIe card in the second CPU x16 slot (the idle 3070 drops to x8) or the M.2 version in the free CPU M.2 slot works; the Kingston NVMe holds the other CPU slot and the Samsung NVMe a chipset slot. Six SATA power connectors are needed too.

The SSD is Antheia's boot drive (ZFS `rpool`): Proxmox, the disks of VMs 1010 and 1012, LXC 1009's root filesystem and an October backup of it. Nothing on it is needed once LXC 1009 has moved: VM 1010 leaves the cluster, VM 1012 was never installed, and Athena already has the ISOs and templates. Before the window, copy `/root` to `/mnt/nvme/backups/antheia-root` on Athena; it holds a dotfiles checkout with uncommitted edits and the October IPMI event log. The SSD is wiped on Athena after the move. Until then it is harmless there: Athena has no ZFS cache file and `zfs-import-scan` is disabled, so `rpool` is not imported, and its UEFI boot order names its own Proxmox partition first.

All five data drives are plain ext4 with no RAID. LXC 1009 `mnemosyne-antheia-olympus` (10.0.1.9) bind-mounts them at the same paths, pools the four WD drives with mergerfs at `/mnt/media`, and exports `/mnt/media` and `/mnt/downloads` over NFS and `/mnt/media` over SMB. The NFS clients are `media-nfs-pvc`, `downloads-nfs-pvc`, `eralyon-archive` and `wplace-archive`.

Athena mounts each drive by UUID at the same path, and LXC 1009 keeps its ID, MAC and IP. Nothing in Kubernetes or Git that points at 10.0.1.9 changes.

## Before the window

Antheia stays up; nothing goes offline.

1. Snapshot etcd on `hydra-olympus-1`: `sudo k3s etcd-snapshot save --name pre-antheia`.
2. Move Longhorn off `hydra-olympus-2`. Stop new replicas landing there:

   ```sh
   kubectl -n longhorn-system patch nodes.longhorn.io hydra-olympus-2 --type merge -p '{"spec":{"allowScheduling":false}}'
   ```

   For every two-replica volume, delete the `hydra-olympus-2` replica once the `hydra-olympus-1` copy is healthy, then drop the volume to one replica:

   ```sh
   ns=longhorn-system
   kubectl -n $ns get replicas.longhorn.io -o json > /tmp/replicas.json
   jq -r '.items[] | select(.spec.nodeID=="hydra-olympus-2") | "\(.metadata.name) \(.spec.volumeName)"' /tmp/replicas.json |
   while read -r replica volume; do
     healthy=$(jq --arg v "$volume" '[.items[] | select(.spec.volumeName==$v and .spec.nodeID=="hydra-olympus-1" and .spec.healthyAt!="" and .spec.failedAt=="")] | length' /tmp/replicas.json)
     [ "$healthy" -ge 1 ] || { echo "skip $volume: no healthy copy on olympus-1"; continue; }
     kubectl -n $ns delete replicas.longhorn.io "$replica"
     kubectl -n $ns patch volumes.longhorn.io "$volume" --type merge -p '{"spec":{"numberOfReplicas":1}}'
   done
   ```

   The skipped volumes live only on `hydra-olympus-2` (`vaultwarden-data-pvc` and `textile-db-1` at the time of writing). Evict them, then wait until no replica reports `hydra-olympus-2`:

   ```sh
   kubectl -n longhorn-system patch nodes.longhorn.io hydra-olympus-2 --type merge -p '{"spec":{"evictionRequested":true}}'
   kubectl -n longhorn-system get replicas.longhorn.io -o json | jq '[.items[] | select(.spec.nodeID=="hydra-olympus-2")] | length'
   ```

3. Set `numberOfReplicas` and `default-replica-count` to 1 in `argocd/longhorn/defaults.yaml`, so new volumes fit on one node.
4. Drain the node: `kubectl drain hydra-olympus-2 --ignore-daemonsets --delete-emptydir-data`. The second `traefik` and `traefik-internal` pods stay Pending because of required anti-affinity; set `replicas: 1` in `argocd/traefik/values.yaml` and `argocd/traefik-internal/values.yaml` after the drain, not before, because their PodDisruptionBudgets would block it.
5. Remove the etcd member. With `hydra-olympus-2` still running, `kubectl delete node hydra-olympus-2`; K3s removes its etcd member. Confirm one member remains on `hydra-olympus-1`:

   ```sh
   t=/var/lib/rancher/k3s/server/tls/etcd
   sudo curl -s --cacert $t/server-ca.crt --cert $t/client.crt --key $t/client.key -X POST https://127.0.0.1:2379/v3/cluster/member/list | jq '.members[].name'
   ```

   Then shut the VM down for good on Antheia: `qm shutdown 1010 && qm set 1010 --onboot 0`. Delete the Longhorn node object: `kubectl -n longhorn-system delete nodes.longhorn.io hydra-olympus-2`.

6. Stage Athena's mounts. `nofail` lets Athena boot before the drives arrive:

   ```sh
   mkdir -p /mnt/sda1 /mnt/sdb1 /mnt/sdc1 /mnt/sdd1 /mnt/downloads
   cat >> /etc/fstab <<'EOF'
   UUID=4094f7cd-c359-450b-87fe-15bc337f1bf7 /mnt/sda1 ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2
   UUID=22aab265-0492-40f2-9590-d344c2c28fda /mnt/sdb1 ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2
   UUID=c0bb08f3-a6c7-4a6c-8499-25da735d111c /mnt/sdc1 ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2
   UUID=4892b114-5eeb-40d6-b01d-b8aa0d25991d /mnt/sdd1 ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2
   UUID=39c4a4ee-8905-4d89-8953-3d470e27585d /mnt/downloads ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2
   EOF
   systemctl daemon-reload
   ```

## The window

Media, downloads and the Eralyon backfill stall from step 1 until LXC 1009 is back. NFS mounts are hard, so their clients wait and resume rather than fail. Powering Athena off takes everything else down with it, including the router VM.

1. Move LXC 1009 to Athena. Bind mounts block migration unless marked shared, which tells Proxmox the same path exists on the target:

   ```sh
   # on Antheia
   pct shutdown 1009
   pct set 1009 -mp0 /mnt/sda1,mp=/mnt/sda1,shared=1 -mp1 /mnt/sdb1,mp=/mnt/sdb1,shared=1 \
     -mp2 /mnt/sdc1,mp=/mnt/sdc1,shared=1 -mp3 /mnt/sdd1,mp=/mnt/sdd1,shared=1 \
     -mp4 /mnt/downloads,mp=/mnt/downloads,shared=1
   pct migrate 1009 athena --target-storage local-lvm
   ```

2. Power Antheia off: `poweroff`. It must not boot on this LAN again with its current install, because it still holds the old cluster config.
3. Drop Antheia from the Proxmox cluster on Athena. Athena alone has one of two votes, so lower the expected count first:

   ```sh
   pvecm expected 1
   pvecm delnode antheia
   rm -r /etc/pve/nodes/antheia
   ```

   This step comes before Athena's reboot; otherwise Athena boots without quorum and starts no guests.

4. Power Athena off, fit the SATA controller, move the six drives over, and power it back on. Port order does not matter; mounts go by UUID.
5. Check on Athena: `findmnt /mnt/sda1 /mnt/sdb1 /mnt/sdc1 /mnt/sdd1 /mnt/downloads`, `pct status 1009` (it starts first, at `startup: order=1`), and `showmount -e 10.0.1.9`. In Kubernetes, the media pods and the backfill Job resume on their own.
6. Wipe the SSD and add it as Proxmox storage. Select it by serial so no other disk can be hit:

   ```sh
   ssd=/dev/disk/by-id/ata-KINGSTON_SUV400S37120G_50026B776A06A590
   wipefs -a "$ssd"* && sgdisk --zap-all "$ssd"
   sgdisk -n1:0:0 "$ssd" && udevadm settle && mkfs.ext4 -L ssd "$ssd-part1"
   mkdir -p /mnt/ssd
   echo 'LABEL=ssd /mnt/ssd ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2' >> /etc/fstab
   systemctl daemon-reload && mount /mnt/ssd
   pvesm add dir ssd --path /mnt/ssd --content iso,vztmpl,backup,snippets
   ```

## After

- Delete Antheia's Repair peer in the NetBird dashboard and remove it from [Repair clients](https://github.com/mia-cx/yggdrasil-spec/blob/main/hosts/repair-clients/README.md).
- Remove its scrape target from Prometheus if it has one (`ygg-node` on 10.0.1.8).
- Update the docs that describe two nodes: [Kubernetes](../../infrastructure/kubernetes.md), [Workload placement](../../infrastructure/workload-placement.md), [NetBird](../../infrastructure/netbird.md), [Network](../../architecture/network.md), [Naming](../../architecture/naming.md), [Reference](../../reference.md), and the `argocd/longhorn` README.
- Remove the empty `/mnt/hdd1`–`/mnt/hdd4` directories on Athena and the matching `mp1`–`mp4` bind mounts on LXC 1002, left over from an earlier plan.
- With one node, every Longhorn volume has a single copy on Athena's NVMe. Longhorn backups are the only second copy.
