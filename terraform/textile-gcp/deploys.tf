# Deploys from GitHub Actions, with no key. A workflow run in mia-cx/textile
# trades GitHub's OIDC token, through Workload Identity Federation, for a
# short-lived token of one environment's deployer account. That account may
# reach the cluster's DNS endpoint, and Kubernetes RBAC lets it change only its
# own environment's namespace.

locals {
  # mia-cx/textile by ID, so a renamed or re-created repository gets nothing.
  textile_repository_id = "1312284815"

  # The workflow that deploys each environment, as GitHub's job_workflow_ref
  # claim: staging from CI on main, production from the release deploy.
  deploy_workflows = {
    production = "mia-cx/textile/.github/workflows/deploy.yml@refs/heads/main"
    staging    = "mia-cx/textile/.github/workflows/ci.yml@refs/heads/main"
  }
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"

  depends_on = [google_project_service.apis]
}

# Only tokens from mia-cx/textile's own runs are accepted at all.
resource "google_iam_workload_identity_pool_provider" "textile" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "textile"
  display_name                       = "mia-cx/textile"

  attribute_mapping = {
    "google.subject"             = "assertion.sub"
    "attribute.job_workflow_ref" = "assertion.job_workflow_ref"
  }
  attribute_condition = "assertion.repository_id == '${local.textile_repository_id}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "deployer" {
  for_each     = local.environments
  account_id   = "${each.value.prefix}-deployer"
  display_name = "Textile ${each.key} deploys"

  depends_on = [google_project_service.apis]
}

# Each environment's deployer is reachable only from the workflow that deploys
# it, on main.
resource "google_service_account_iam_member" "deployer_github" {
  for_each           = local.environments
  service_account_id = google_service_account.deployer[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.job_workflow_ref/${local.deploy_workflows[each.key]}"
}

# Reaching the cluster and reading it; what a deployer may change is RBAC's.
resource "google_project_iam_member" "deployer_cluster" {
  for_each = local.environments
  project  = local.project
  role     = "roles/container.clusterViewer"
  member   = google_service_account.deployer[each.key].member
}

# --- Kubernetes: namespaces and who may deploy into them ----------------------

data "google_client_config" "current" {}

# The DNS endpoint carries a publicly trusted certificate, and every request
# carries the applying identity's Google token.
provider "kubernetes" {
  host  = "https://${google_container_cluster.textile.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint}"
  token = data.google_client_config.current.access_token
}

resource "kubernetes_namespace_v1" "textile" {
  for_each = local.environments

  metadata {
    name = each.value.namespace
  }
}

# A deployer edits its own namespace's workloads, Services, Secrets and
# service accounts. It can't grant roles or touch the other environment.
resource "kubernetes_role_binding_v1" "deployer" {
  for_each = local.environments

  metadata {
    name      = "textile-deployer"
    namespace = kubernetes_namespace_v1.textile[each.key].metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "edit"
  }

  subject {
    api_group = "rbac.authorization.k8s.io"
    kind      = "User"
    name      = google_service_account.deployer[each.key].email
  }
}

# `edit` doesn't cover the Secret Manager add-on's SecretProviderClasses, which
# say which secrets each workload mounts. A deployer manages its own
# namespace's; the secrets themselves stay readable only by the pods' account.
resource "kubernetes_role_v1" "deployer_secret_mounts" {
  for_each = local.environments

  metadata {
    name      = "textile-deployer-secret-mounts"
    namespace = kubernetes_namespace_v1.textile[each.key].metadata[0].name
  }

  rule {
    api_groups = ["secrets-store.csi.x-k8s.io"]
    resources  = ["secretproviderclasses"]
    verbs      = ["get", "list", "watch", "create", "update", "patch", "delete"]
  }
}

resource "kubernetes_role_binding_v1" "deployer_secret_mounts" {
  for_each = local.environments

  metadata {
    name      = "textile-deployer-secret-mounts"
    namespace = kubernetes_namespace_v1.textile[each.key].metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.deployer_secret_mounts[each.key].metadata[0].name
  }

  subject {
    api_group = "rbac.authorization.k8s.io"
    kind      = "User"
    name      = google_service_account.deployer[each.key].email
  }
}
