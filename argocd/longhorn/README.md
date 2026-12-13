# Longhorn

ArgoCD installs Longhorn from the upstream `deploy/longhorn.yaml` at the tag in `kustomization.yaml`, with our defaults in `defaults.yaml`. New volumes get 2 replicas, because two nodes can never hold the stock 3. `defaults.yaml` sets both places Longhorn reads a replica count from:

- `longhorn-storageclass`, which Longhorn rebuilds the `longhorn` StorageClass from.
- `default-replica-count` in `longhorn-default-setting`, for volumes created without a StorageClass count (`longhorn-static`, the Longhorn UI).

Existing volumes keep their count. Change one with `kubectl patch volumes.longhorn.io -n longhorn-system <pvc-id> --type merge -p '{"spec":{"numberOfReplicas":2}}'`.

## Disks

Each node's root filesystem holds its default disk at `/var/lib/longhorn/`, untagged. hydra-olympus-1 also has a disk tagged `nvme` at `/var/lib/longhorn-nvme`: a qcow2 image (`scsi2`, 200G) on Athena's `nvme` storage, the 2 TB NVMe. `defaults.yaml` sets `allow-empty-disk-selector-volume` to `false`, so only volumes that ask for the tag land there: the `longhorn-nvme` StorageClass in `argocd/k3s`.

The disk list is live node config, not in Git. To grow the disk, run `qm resize 1003 scsi2 +<size>G` on Athena, then `sudo resize2fs /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi2` on the node; Longhorn picks up the new size. To recreate it on a fresh node:

```sh
# on the node, after attaching the disk
sudo mkfs.ext4 -L longhorn-nvme /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi2
sudo mkdir -p /var/lib/longhorn-nvme
echo 'LABEL=longhorn-nvme /var/lib/longhorn-nvme ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
sudo mount /var/lib/longhorn-nvme
# anywhere with kubectl
kubectl -n longhorn-system patch nodes.longhorn.io hydra-olympus-1 --type merge \
  -p '{"spec":{"disks":{"nvme":{"path":"/var/lib/longhorn-nvme","allowScheduling":true,"storageReserved":0,"tags":["nvme"],"diskType":"filesystem"}}}}'
```

## Nightly trim and snapshot cleanup

`recurring-jobs.yaml` runs two Longhorn recurring jobs on every volume in the `default` group
(those without recurring jobs of their own): `filesystem-trim` at 03:30 UTC hands the blocks a
filesystem has freed back to the disk, and `snapshot-cleanup` at 04:00 purges system snapshots
marked removed. Without the trim, a volume that rewrites a lot keeps every block it ever wrote:
the wplace-archive shards once held 194 GB of the NVMe disk for 54 GB of files, and new volumes
could no longer be scheduled there. To trim one volume now, POST
`/v1/volumes/<pvc-id>?action=trimFilesystem` to `longhorn-backend:9500` from inside the cluster.

## Backups

The `default` BackupTarget points at `nfs://10.0.1.9:/mnt/media/longhorn-backups` on the media NFS share. It is a live setting, not in Git; set it with `kubectl -n longhorn-system patch settings.longhorn.io backup-target --type merge -p '{"value":"nfs://10.0.1.9:/mnt/media/longhorn-backups"}'` on Longhorn 1.7, or on the `default` BackupTarget from 1.8 on. Nothing schedules backups; take one before every upgrade.

## Upgrades

Upgrades go one minor version at a time, each tag change in a PR of its own, after reading Longhorn's upgrade notes for that version:

1. Back up every attached volume, and confirm each node keeps more than `storage-minimal-available-percentage` (25%) free.
2. Merge the tag change and wait for every Longhorn pod to run the new version.
3. Move every volume to the new engine: set `concurrent-automatic-engine-upgrade-per-node-limit` to `3`, wait until no volume reports the old `currentImage`, then set it back to `0`.
4. Check that every attached volume is `healthy` before the next hop.

Longhorn was first installed by hand with `kubectl apply`. ArgoCD took over those objects in place on 2026-10-31. The first sync set `default-replica-count` to 2 (it was 1), restored the stock labels on `longhorn-storageclass` and added Argo's `argocd.argoproj.io/tracking-id` annotations. No pod restarted and no volume changed.

Sync is automated with `selfHeal` and without prune, so dropping an object from the manifest never deletes it from the cluster. The Application has no `resources-finalizer`, so deleting it leaves every Longhorn object and volume in place.
