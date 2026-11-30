resource "authentik_brand" "branding" {
  domain              = var.authentik.domain
  branding_title      = trimspace(var.authentik.branding.title) != "" ? var.authentik.branding.title : "authentik"
  branding_logo       = trimspace(var.authentik.branding.logo) != "" ? var.authentik.branding.logo : "/static/dist/assets/icons/icon_left_brand.svg"
  branding_favicon    = trimspace(var.authentik.branding.favicon) != "" ? var.authentik.branding.favicon : "/static/dist/assets/icons/icon.png"
  default_application = try(trimspace(var.authentik.branding.default_application) != "", false) ? authentik_application.oidc_app[trimspace(var.authentik.branding.default_application)].uuid : null
  flow_authentication = authentik_flow.berg_authentication_flow.uuid
}
