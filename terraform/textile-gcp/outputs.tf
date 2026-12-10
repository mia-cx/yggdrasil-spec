output "cluster_name" {
  description = "GKE Autopilot cluster name"
  value       = google_container_cluster.textile.name
}

output "cluster_location" {
  description = "GKE cluster region"
  value       = google_container_cluster.textile.location
}

output "cluster_dns_endpoint" {
  description = "The control plane's IAM-authorized DNS endpoint"
  value       = google_container_cluster.textile.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint
}

output "bot_host_google_service_accounts" {
  description = "Per environment, the email its bot hosts' Kubernetes service account annotates as iam.gke.io/gcp-service-account"
  value       = { for env, account in google_service_account.bot_host : env => account.email }
}

output "bot_host_kubernetes_service_accounts" {
  description = "Per environment, the namespace and name its Workload Identity binding trusts"
  value       = { for env, e in local.environments : env => "${e.namespace}/${local.bot_host_service_account}" }
}

output "secret_ids" {
  description = "Per environment, Secret Manager secret IDs keyed by the bot-host env var each feeds"
  value = {
    for env in keys(local.environments) : env => {
      for id, secret in local.secrets : secret.variable => google_secret_manager_secret.bot_host[id].secret_id
      if secret.environment == env
    }
  }
}

output "github_workload_identity_provider" {
  description = "The workload_identity_provider google-github-actions/auth takes"
  value       = google_iam_workload_identity_pool_provider.textile.name
}

output "deployers" {
  description = "Per environment, the service_account its deploy job signs in as"
  value       = { for env, account in google_service_account.deployer : env => account.email }
}
