# Caelestis Green

- Frontend: https://green.caelest.is
- Backend for the userscript: https://green.caelest.is/backend

Team Green's own Caelestis server for Wplace events, separate from `event.caelest.is` and the main
server at `caelest.is`. It shares no database, storage, or tokens with either, so painters invited
here see only this server's templates and lobbies.

The upstream Helm chart runs the Bun backend and Node frontend in one pod, with SQLite and template
objects on one 5 GiB Longhorn volume. Traefik routes `/backend` to the backend and everything else to
the frontend; HTTP redirects to HTTPS. The `caelestis-green-tls` certificate renews through the
`letsencrypt-cloudflare` issuer.

Values pin backend 1.11.1 and frontend 1.1.0 by Docker Hub digest; the Application pins the chart to
their release commit `ceafd741488dd31ef94d9bdf599fa22f58d42e0a`.

Provisioning:

1. The DNS-only `green.caelest.is` CNAME points to `yggdrasil.mia.cx`.
2. Create `caelestis-server` in namespace `caelestis-green` with separate random `ADMIN_TOKEN` and
   `CAELESTIS_READ_TOKEN` entries. Keep their values outside Git.

Add the server in the userscript with the admin token, then create access tokens for the painters you
invite. Set `server.openAccess: true` in `values.yaml` to let anyone with the address join instead.

Back up the volume before upgrades; Longhorn replicas do not replace backups. Remove the Application
and its namespace when the event ends.
