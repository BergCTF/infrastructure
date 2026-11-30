locals {
  discord_role_groups = {
    for group, role_id in try(var.bootstrap.authentication.discord.role_mappings, {}) :
    group => role_id
  }

  discord_mapping_config = {
    guild_id          = var.bootstrap.authentication.discord.guild_id
    role_groups       = local.discord_role_groups
    internal_role_ids = sort(tolist(try(var.bootstrap.authentication.discord.internal_role_ids, [])))
  }
}

resource "authentik_property_mapping_source_oauth" "discord" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name = "Discord guild and role mapping"
  expression = templatefile("${path.module}/templates/discord-mapping.py.tftpl", {
    config_json = jsonencode(local.discord_mapping_config)
  })
}

resource "authentik_flow" "discord_authentication" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name        = "Discord authentication"
  title       = "Continue with Discord"
  slug        = "discord-authentication"
  designation = "authentication"
  # OAuth callbacks do not carry Authentik's internal "is_redirected" marker.
  authentication     = "none"
  policy_engine_mode = "all"
}

resource "authentik_flow" "discord_enrollment" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name               = "Discord enrollment"
  title              = "Continue with Discord"
  slug               = "discord-enrollment"
  designation        = "enrollment"
  authentication     = "none"
  policy_engine_mode = "all"
}

resource "authentik_policy_expression" "discord_admission" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name       = "Discord guild admission"
  expression = file("${path.module}/templates/discord-admission.py")
}

resource "authentik_policy_binding" "discord_admission" {
  for_each = var.bootstrap.authentication.discord.enabled ? {
    authentication = authentik_flow.discord_authentication
    enrollment     = authentik_flow.discord_enrollment
  } : {}

  target         = each.value.uuid
  policy         = authentik_policy_expression.discord_admission.id
  order          = 0
  timeout        = 10
  failure_result = false
}

resource "authentik_stage_user_write" "discord_enrollment" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name                     = "Discord enrollment user creation"
  user_creation_mode       = "create_when_required"
  create_users_as_inactive = false
  user_type                = "external"
}

resource "authentik_stage_user_login" "discord" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  name = "Discord source login"
}

resource "authentik_flow_stage_binding" "discord_enrollment" {
  lifecycle { enabled = var.bootstrap.authentication.discord.enabled }
  target = authentik_flow.discord_enrollment.uuid
  stage  = authentik_stage_user_write.discord_enrollment.id
  order  = 10
}

resource "authentik_flow_stage_binding" "discord_login" {
  for_each = var.bootstrap.authentication.discord.enabled ? {
    authentication = authentik_flow.discord_authentication
    enrollment     = authentik_flow.discord_enrollment
  } : {}

  target = each.value.uuid
  stage  = authentik_stage_user_login.discord.id
  order  = 100
}

resource "authentik_source_oauth" "discord" {
  name                = "Discord"
  slug                = "discord"
  provider_type       = "discord"
  consumer_key        = var.bootstrap.authentication.discord.client_id
  consumer_secret     = var.bootstrap.authentication.discord.client_secret
  additional_scopes   = "guilds guilds.members.read"
  authentication_flow = authentik_flow.discord_authentication.uuid
  enrollment_flow     = authentik_flow.discord_enrollment.uuid
  property_mappings   = [authentik_property_mapping_source_oauth.discord.id]
  group_matching_mode = "name_link"
  user_matching_mode  = "identifier"
  promoted            = true

  lifecycle {
    enabled = var.bootstrap.authentication.discord.enabled
    precondition {
      condition     = try(can(regex("^[0-9]+$", var.bootstrap.authentication.discord.guild_id)), false)
      error_message = "Discord login requires a numeric guild_id."
    }
    precondition {
      condition     = length(var.bootstrap.authentication.discord.role_mappings) == 0 || alltrue([for role_id in values(var.bootstrap.authentication.discord.role_mappings) : can(regex("^[0-9]+$", role_id))])
      error_message = "Discord role IDs must be numeric strings."
    }
    precondition {
      condition     = length(setsubtract(toset(keys(var.bootstrap.authentication.discord.role_mappings)), toset(keys(var.bootstrap.groups)))) == 0
      error_message = "Discord role mappings must target groups configured in bootstrap.groups."
    }
    precondition {
      condition     = alltrue([for role_id in try(var.bootstrap.authentication.discord.internal_role_ids, []) : can(regex("^[0-9]+$", role_id))])
      error_message = "Discord internal role IDs must be numeric strings."
    }
  }

  depends_on = [
    authentik_policy_binding.discord_admission,
    authentik_flow_stage_binding.discord_login,
    authentik_flow_stage_binding.discord_enrollment,
  ]
}
