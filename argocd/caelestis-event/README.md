# Caelestis Event

- Frontend: https://event.caelest.is
- Backend for the userscript: https://event.caelest.is/backend

A Caelestis server for Wplace events, separate from the main server at `caelest.is`. It shares no
database, storage, or tokens with it, so painters invited here see only this server's templates.

The upstream Helm chart runs the Node backend and Node frontend in one pod, with SQLite and template
objects on one 30 GiB Longhorn volume; tile snapshots for timelapses and stats need the room.
Traefik routes `/backend` to the backend and everything else to the frontend; HTTP redirects to
HTTPS. The `caelestis-event-tls` certificate renews through the
`letsencrypt-cloudflare` issuer.

Values pin backend 2.1.0 and frontend 1.3.1 by Docker Hub digest. The Application pins the chart to
the backend 1.14.0 release commit `91211645edc9e3a5ff458a5142145bcff6945ab8`, the last chart with
SQLite and filesystem storage; from 2.0.0 the upstream chart runs only PostgreSQL and S3. The 2.x
images still run SQLite and filesystem storage from the same environment variables.

Provisioning:

1. The DNS-only `event.caelest.is` CNAME points to `yggdrasil.mia.cx`.
2. Create `caelestis-server` in namespace `caelestis-event` with separate random `ADMIN_TOKEN` and
   `CAELESTIS_READ_TOKEN` entries. Keep their values outside Git.

Add the server in the userscript with the admin token, then create access tokens for the painters you
invite. Set `server.openAccess: true` in `values.yaml` to let anyone with the address join instead.

Back up the volume before upgrades; Longhorn replicas do not replace backups. Remove the Application
and its namespace when the event ends.
