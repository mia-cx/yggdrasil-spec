# Textile's bot hosts on Google Cloud: a private GKE Autopilot cluster in
# us-east1, next to Discord, holding production and staging in a namespace
# each. The cluster holds no database: bot
# hosts keep their state on Cloudflare (Durable Objects and D1, pinned to
# eastern North America). Nothing here takes inbound traffic: the dispatch
# Worker reaches bot hosts through Cloudflare Tunnel, which a later change
# adds. The provider authenticates via Application Default Credentials only
# (README step 2).

locals {
  project = "textile-515510"
  region  = "us-east1"

  # Each environment's bot hosts run in their own namespace, as their own
  # Google service account, and read only their own secrets. `prefix` names
  # all three.
  environments = {
    production = { namespace = "textile", prefix = "textile" }
    staging    = { namespace = "textile-staging", prefix = "textile-staging" }
  }

  # The Kubernetes service account bot-host pods run as, in each namespace.
  bot_host_service_account = "textile-bot-host"

  # Secrets an environment's pods read, by name after the environment's prefix,
  # and the env var each feeds. Bot hosts, central and cloudflared run as the
  # same service account until central moves to Cloudflare.
  bot_host_secrets = {
    "token-vault-key"  = "TOKEN_VAULT_KEY"
    "bot-host-secret"  = "BOT_HOST_SECRET"
    "allowed-user-ids" = "DISCORD_OAUTH_ALLOWED_USER_IDS"
    # The storage Worker on Cloudflare: its shared secret, and the Cloudflare
    # Access service token its hostname requires.
    "storage-secret"               = "STORAGE_SECRET"
    "storage-access-client-id"     = "STORAGE_ACCESS_CLIENT_ID"
    "storage-access-client-secret" = "STORAGE_ACCESS_CLIENT_SECRET"
    # The Cloudflare Tunnel token cloudflared runs with, beside the bot hosts.
    "tunnel-token" = "TUNNEL_TOKEN"
    # Central: Discord sign-in, sealed logins, and the waitlist in the
    # community server.
    "oauth-client-secret"        = "DISCORD_OAUTH_CLIENT_SECRET"
    "oauth-encryption-key"       = "OAUTH_ENCRYPTION_KEY"
    "community-bot-token"        = "DISCORD_COMMUNITY_BOT_TOKEN"
    "community-guild-id"         = "DISCORD_COMMUNITY_GUILD_ID"
    "community-waitlist-role-id" = "DISCORD_COMMUNITY_WAITLIST_ROLE_ID"
    # The bundling Worker on Cloudflare, which bot hosts call to bundle a publish.
    "bundler-secret" = "BUNDLER_SECRET"
    # Central's Worker on Cloudflare: the Access service token that admits it
    # to each bot host's Tunnel hostname.
    "central-access-client-id"     = "BOT_HOST_ACCESS_CLIENT_ID"
    "central-access-client-secret" = "BOT_HOST_ACCESS_CLIENT_SECRET"
    # The dispatch Worker on Cloudflare, which bot hosts post workflow runs to.
    "dispatch-secret" = "DISPATCH_SECRET"
  }

  # Every environment's secrets, keyed by Secret Manager ID.
  secrets = merge([
    for env, e in local.environments : {
      for name, variable in local.bot_host_secrets :
      "${e.prefix}-${name}" => { environment = env, variable = variable }
    }
  ]...)
}

provider "google" {
  project = local.project
  region  = local.region
}

resource "google_project_service" "apis" {
  for_each = toset([
    "cloudresourcemanager.googleapis.com", # Project IAM bindings.
    "compute.googleapis.com",
    "container.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com", # Workload Identity token exchange.
    "secretmanager.googleapis.com",
    "sts.googleapis.com", # GitHub's tokens exchanged for Google's (deploys.tf).
  ])

  service = each.value

  # Turning an API off would break whatever else in the project uses it.
  disable_on_destroy = false
}

# --- Network ----------------------------------------------------------------

resource "google_compute_network" "textile" {
  name                    = "textile"
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"

  depends_on = [google_project_service.apis]
}

# A custom VPC has no ingress allow rules, so nothing reaches the nodes from
# outside; GKE adds only the rules its own control plane needs.
resource "google_compute_subnetwork" "textile" {
  name          = "textile-us-east1"
  region        = local.region
  network       = google_compute_network.textile.id
  ip_cidr_range = "10.0.0.0/20" # Nodes.

  # Private nodes reach Google APIs without NAT.
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.4.0.0/16"
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.8.0.0/20"
  }
}

resource "google_compute_router" "textile" {
  name    = "textile"
  region  = local.region
  network = google_compute_network.textile.id
}

# Egress for private nodes and pods: Gateway WebSockets, REST, voice UDP and
# npm installs.
resource "google_compute_router_nat" "textile" {
  name                               = "textile"
  router                             = google_compute_router.textile.name
  region                             = local.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  # Every Gateway shard holds a socket to the same few Discord addresses, and
  # a static allocation caps a node at 64 connections per destination.
  # Dynamic allocation grows a busy node's share instead.
  enable_dynamic_port_allocation      = true
  enable_endpoint_independent_mapping = false
  min_ports_per_vm                    = 1024
  max_ports_per_vm                    = 65536

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# --- GKE Autopilot ----------------------------------------------------------

resource "google_container_cluster" "textile" {
  name             = "textile"
  location         = local.region
  enable_autopilot = true

  network    = google_compute_network.textile.id
  subnetwork = google_compute_subnetwork.textile.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  release_channel {
    channel = "REGULAR"
  }

  # People and deploys reach the control plane only on its DNS endpoint, where
  # every request carries a Google identity that IAM checks before RBAC does.
  # An IP allowlist would need fixed source addresses, which neither the owner's
  # devices nor olympus have, and anyone at an allowed address could try
  # leaked credentials; IAM access works from anywhere and is revoked per
  # identity. The external IP endpoint is off. The internal one stays for the
  # nodes, since GKE doesn't document how nodes reach a control plane with
  # every IP endpoint disabled.
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = true
  }

  # GKE requires authorized networks with a private endpoint. Listing none
  # leaves the internal endpoint to the cluster's own node and pod ranges,
  # which are always allowed; the DNS endpoint ignores this list.
  master_authorized_networks_config {
    gcp_public_cidrs_access_enabled = false
  }

  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = true
    }
  }

  # Autopilot enables Workload Identity (pool textile-515510.svc.id.goog) and
  # Dataplane V2, which enforces NetworkPolicy.

  # Pods mount their Secret Manager secrets as files through the CSI driver,
  # as their own Workload Identity, so no secret is copied into Kubernetes.
  secret_manager_config {
    enabled = true
  }

  deletion_protection = true
}

# --- Secrets and identity -----------------------------------------------------

# Empty containers. Each value is added by hand (README step 5).
resource "google_secret_manager_secret" "bot_host" {
  for_each  = local.secrets
  secret_id = each.key

  labels = {
    app         = "textile-bot-host"
    environment = each.value.environment
  }

  replication {
    user_managed {
      replicas {
        location = local.region
      }
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_service_account" "bot_host" {
  for_each     = local.environments
  account_id   = "${each.value.prefix}-bot-host"
  display_name = "Textile ${each.key} bot hosts"

  depends_on = [google_project_service.apis]
}

# Each environment's bot-host pods act as its account through Workload
# Identity. The pool exists once the cluster does.
resource "google_service_account_iam_member" "bot_host_workload_identity" {
  for_each           = local.environments
  service_account_id = google_service_account.bot_host[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${local.project}.svc.id.goog[${each.value.namespace}/${local.bot_host_service_account}]"

  depends_on = [google_container_cluster.textile]
}

# An environment's account reads its own secrets, never the other's.
resource "google_secret_manager_secret_iam_member" "bot_host" {
  for_each  = local.secrets
  secret_id = google_secret_manager_secret.bot_host[each.key].id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.bot_host[each.value.environment].member
}
