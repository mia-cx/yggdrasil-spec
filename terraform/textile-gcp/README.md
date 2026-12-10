# Textile on Google Cloud

The Google Cloud half of Textile: bot hosts on GKE Autopilot, in project `textile-515510`, region `us-east1`, next to Discord. One cluster holds production in namespace `textile` and staging in namespace `textile-staging`. Each environment's bot hosts act as their own service account and read only their own secrets. The cluster holds no database: bot hosts keep their state on Cloudflare, in Durable Objects and D1 pinned to eastern North America. Until staging moves here, it keeps running on olympus from [`argocd/textile/`](../../argocd/textile/README.md). Nothing here takes inbound traffic. The dispatch Workers on Cloudflare will reach bot hosts through Cloudflare Tunnel.

| Resource                                                                                 | What it is                                                                                                                                 |
| ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| VPC `textile`, subnet `textile-us-east1`                                                 | Nodes `10.0.0.0/20`, pods `10.4.0.0/16`, services `10.8.0.0/20`. No ingress firewall rules.                                                |
| Cloud Router and Cloud NAT `textile`                                                     | Egress for private nodes and pods, with dynamic port allocation so many Gateway sockets to the same Discord address fit on one node.       |
| GKE Autopilot cluster `textile`                                                          | Regional, regular channel, private nodes, Workload Identity. People and ArgoCD reach the control plane on its IAM-authorized DNS endpoint. |
| Secrets `textile-token-vault-key`, `textile-bot-host-secret`, `textile-allowed-user-ids` | Production's, in Secret Manager, replicated in `us-east1` only. They start empty.                                                          |
| Secrets `textile-storage-secret`, `textile-storage-access-client-id`, `…-client-secret`  | Production's storage Worker secret, and the Cloudflare Access service token that guards the storage Worker's hostname.                     |
| The same three, prefixed `textile-staging-`                                              | Staging's, likewise.                                                                                                                       |
| Service account `textile-bot-host`                                                       | Production's bot-host pods act as it through Kubernetes service account `textile/textile-bot-host`. It reads production's secrets only.    |
| Service account `textile-staging-bot-host`                                               | Staging's, through `textile-staging/textile-bot-host`. It reads staging's secrets only.                                                    |
| Namespaces `textile` and `textile-staging`                                               | Production's and staging's.                                                                                                                |
| Workload Identity pool `github`, provider `textile`                                      | Trades GitHub Actions' OIDC tokens for Google ones, for runs in `mia-cx/textile` only (by repository ID).                                   |
| Service accounts `textile-deployer`, `textile-staging-deployer`                          | What deploys act as. Each can be used only by its environment's workflow on `main`, and edits only its own namespace (`edit` role).        |

OpenTofu refuses to destroy the cluster.

## First apply

Run these from a machine where `gcloud` is signed in as a project owner. Each step runs once.

1. Create the state bucket, with versioning on so every state stays recoverable:

   ```sh
   gcloud storage buckets create gs://textile-515510-tofu-state \
     --project=textile-515510 --location=us-east1 \
     --uniform-bucket-level-access --public-access-prevention \
     && gcloud storage buckets update gs://textile-515510-tofu-state --versioning
   ```

   `buckets create` has no versioning flag, so the `update` turns it on.

2. Give OpenTofu credentials. The provider reads Application Default Credentials and nothing else:

   ```sh
   gcloud auth application-default login
   gcloud auth application-default set-quota-project textile-515510
   ```

3. Initialize:

   ```sh
   cd terraform/textile-gcp
   tofu init
   ```

4. Apply it in two passes. The Kubernetes provider reaches the cluster through its DNS endpoint, which doesn't exist until the cluster does, so create the cluster first:

   ```sh
   tofu apply -target=google_container_cluster.textile
   tofu plan -out=textile.tfplan
   tofu apply textile.tfplan
   ```

   Expect 40 resources in all. The cluster takes 10 to 15 minutes. If the apply fails right after the APIs turn on, wait a minute and run it again: newly enabled APIs take a moment to answer.

5. Put each secret's value. Generate each key once and keep that exact value: the vault key's saved copies are the only way to read the stored bot tokens, so they must match what Secret Manager holds.

   ```sh
   # TOKEN_VAULT_KEY: a new key, not staging's. Save the printed value in your
   # password manager as "Textile production TOKEN_VAULT_KEY" and offline, then
   # upload it.
   key=$(openssl rand -base64 32 | tr -d '\n'); printf '%s\n' "$key"
   printf %s "$key" | gcloud secrets versions add textile-token-vault-key \
     --project=textile-515510 --data-file=-

   # BOT_HOST_SECRET: central's dispatch Worker needs the same value, so save the
   # printed value until the Cloudflare change asks for it.
   key=$(openssl rand -base64 32 | tr -d '\n'); printf '%s\n' "$key"
   printf %s "$key" | gcloud secrets versions add textile-bot-host-secret \
     --project=textile-515510 --data-file=-
   unset key

   # DISCORD_OAUTH_ALLOWED_USER_IDS: comma-separated Discord user IDs.
   printf %s '<id>,<id>' | gcloud secrets versions add textile-allowed-user-ids \
     --project=textile-515510 --data-file=-
   ```

   The three storage secrets come from Cloudflare: `STORAGE_SECRET` is the value given to the storage Worker with `wrangler secret put`, and the Access pair is the service token created for the storage Worker's hostname (`apps/docs/content/operating.md` in mia-cx/textile).

   Staging's secrets take the same commands with the `textile-staging-` prefix. Its vault key is another new one, saved as "Textile staging TOKEN_VAULT_KEY", and its allowlist names only the owner.

6. Check that you can reach the cluster:

   ```sh
   gcloud container clusters get-credentials textile --project=textile-515510 \
     --location=us-east1 --dns-endpoint
   kubectl get namespaces
   ```

## Monthly cost

At launch size: two production bot-host pods of 0.25 vCPU and 512 MiB each, all month. Staging adds its own pods at the same rates, about $10 a month for each one it runs.

| Item                        | Calculation                                        | Monthly       | Source                                                                                                      |
| --------------------------- | -------------------------------------------------- | ------------- | ----------------------------------------------------------------------------------------------------------- |
| Autopilot pod CPU           | 2 × 0.25 vCPU × $32.485                            | $16.24        | [GKE pricing](https://cloud.google.com/kubernetes-engine/pricing), `us-east1`                               |
| Autopilot pod memory        | 2 × 0.5 GiB × $3.593425                            | $3.59         | [GKE pricing](https://cloud.google.com/kubernetes-engine/pricing), `us-east1`                               |
| Autopilot ephemeral storage | 2 × 1 GiB × $0.101397                              | $0.20         | GKE pricing, `us-east1`; the 1 GiB per pod is unverified                                                    |
| Cluster management fee      | $0.10/h = $73.00, less the $74.40 free-tier credit | $0.00         | [GKE pricing](https://cloud.google.com/kubernetes-engine/pricing)                                           |
| Cloud NAT gateway           | 2 nodes × $0.0014/h                                | $2.04         | [Cloud NAT pricing](https://cloud.google.com/nat/pricing); node count unverified                            |
| Cloud NAT address           | 1 IP × $0.005/h                                    | $3.65         | [Cloud NAT pricing](https://cloud.google.com/nat/pricing)                                                   |
| Cloud NAT data processing   | about 10 GiB × $0.045                              | $0.45         | Cloud NAT pricing; the traffic is unverified                                                                |
| Internet egress             | Gateway, REST and voice traffic out                | unverified    | [Network pricing](https://cloud.google.com/vpc/network-pricing)                                             |
| Secret Manager              | 12 active versions, under 10,000 reads: 6 × $0.06  | $0.36         | [Secret Manager pricing](https://cloud.google.com/secret-manager/pricing): 6 versions and 10,000 reads free |
| State bucket                | a few KB                                           | < $0.01       | unverified                                                                                                  |
| **Total**                   |                                                    | **about $26** | plus egress, and Cloudflare's Durable Objects and D1                                                        |

The pod rates are the monthly `us-east1` prices for the default general-purpose compute platform. The free-tier credit covers one Autopilot or zonal cluster per billing account, so a second cluster on the same account pays the full $73.00. A database can join this cluster later, once revenue pays for one.

## Deploying from GitHub Actions

No key exists. A job in `mia-cx/textile` asks for `id-token: write`, then signs in with [`google-github-actions/auth`](https://github.com/google-github-actions/auth), passing `workload_identity_provider` and `service_account` from `tofu output github_workload_identity_provider` and `tofu output deployers`. Staging's deployer works only for `.github/workflows/ci.yml` on `main`, and production's only for `.github/workflows/deploy.yml` on `main`. The job then fetches credentials with `gcloud container clusters get-credentials textile --project=textile-515510 --location=us-east1 --dns-endpoint` (the `gke-gcloud-auth-plugin` component is needed) and applies its environment's manifests.

## Next steps

These are separate changes:

1. Kubernetes manifests for each environment's bot hosts, in `mia-cx/textile`: StatefulSet, headless Service, NetworkPolicy, and service account `textile-bot-host` annotated with `iam.gke.io/gcp-service-account`, using the email `tofu output bot_host_google_service_accounts` gives for that environment. Plus the deploy jobs above.
2. Cloudflare Tunnel from the cluster to the dispatch Worker, with `cloudflared` as a Deployment.
3. Secret sync from Secret Manager into the cluster, for example with GKE's Secret Manager add-on or External Secrets.
