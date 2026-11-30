locals {
  infra_repo_uses_ssh = (
    startswith(var.infra_repo, "ssh://") ||
    can(regex("^[^/]+@[^/:]+:", var.infra_repo))
  )
  challenge_repo_uses_ssh = var.challenge_repo != null && (
    startswith(var.challenge_repo, "ssh://") ||
    can(regex("^[^/]+@[^/:]+:", var.challenge_repo))
  )

  effective_infra_repo_deploy_key = (
    var.infra_repo_deploy_key != null ? var.infra_repo_deploy_key :
    try(tls_private_key.infra_repo[0].private_key_openssh, null)
  )
  effective_challenge_repo_deploy_key = (
    var.challenge_repo_deploy_key != null ? var.challenge_repo_deploy_key :
    try(tls_private_key.challenge_repo[0].private_key_openssh, null)
  )
}

resource "tls_private_key" "infra_repo" {
  count     = var.infra_repo_deploy_key == null && local.infra_repo_uses_ssh ? 1 : 0
  algorithm = "ED25519"
}

resource "tls_private_key" "challenge_repo" {
  count     = var.challenge_repo_deploy_key == null && local.challenge_repo_uses_ssh ? 1 : 0
  algorithm = "ED25519"
}

output "infra_repo_deploy_key_public" {
  description = "Generated OpenSSH public key for the infrastructure repository, if its URL uses SSH and no key override was supplied."
  value       = try(tls_private_key.infra_repo[0].public_key_openssh, null)
}

output "challenge_repo_deploy_key_public" {
  description = "Generated OpenSSH public key for the challenge repository, if its URL uses SSH and no key override was supplied."
  value       = try(tls_private_key.challenge_repo[0].public_key_openssh, null)
}
