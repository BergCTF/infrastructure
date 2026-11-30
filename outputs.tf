output "kubeconfig" {
  value     = module.cluster.raw_kubeconfig
  sensitive = true
}

output "talosconfig" {
  value     = module.cluster.talosconfig
  sensitive = true
}

output "infra_repo_deploy_key_public" {
  description = "Generated OpenSSH public key for the infrastructure repository, if applicable."
  value       = module.cluster_bootstrap.infra_repo_deploy_key_public
}

output "challenge_repo_deploy_key_public" {
  description = "Generated OpenSSH public key for the challenge repository, if applicable."
  value       = module.cluster_bootstrap.challenge_repo_deploy_key_public
}
