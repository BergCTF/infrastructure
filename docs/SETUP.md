# Cluster setup

The [deployment guide](DEPLOYING.md) covers cluster provisioning and GitOps
bootstrap. The snippets below extend the inputs to the [root module](../README.md).

## Git access

Git authentication is supplied to the cluster as credentials.

### Forgejo over SSH

For SSH repository URLs, the module generates a separate Ed25519 deploy key
for each repository unless you pass a private key override. After the first
bootstrap apply, register the generated public keys as read-only deploy keys
in Forgejo. The module outputs `infra_repo_deploy_key_public` and, when a
challenge repository uses SSH, `challenge_repo_deploy_key_public`. If this
module is nested in another root module, pass these outputs through that root
to read them with `tofu output`. HTTPS repositories do not need SSH keys.
Argo CD will retry repository access until you register the generated public
key.
The generated private keys are stored in OpenTofu state; protect access to
that state.

Get the Forgejo SSH host key or its fingerprint from the server administrator.
You can collect the public key with `ssh-keyscan`, then compare its fingerprint
with the independently provided fingerprint before trusting it:

```bash
ssh-keyscan -t ed25519 forgejo.example.org > forgejo_known_hosts
ssh-keygen -lf forgejo_known_hosts
```

The administrator can get the server-side fingerprint with
`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`. Only add the scanned key to
`git_ssh_known_hosts` after the fingerprints match. `ssh-keyscan` by itself
does not verify the server's identity. For a non-default SSH port, include
`-p 2222` in the scan; the known_hosts entry uses `[host]:port`, for example:

```text
[forgejo.example.org]:2222 ssh-ed25519 AAAA...
```

If you want to provide your own deploy keys, declare the optional overrides:

```hcl
variable "forgejo_deploy_keys" {
  type = object({
    infra_deploy_key     = optional(string)
    challenge_deploy_key = optional(string)
  })
  sensitive = true
}
```

In your existing infrastructure module call, merge in these settings:

```hcl
git_credentials     = var.forgejo_deploy_keys # optional; omit to generate keys for SSH URLs
git_ssh_known_hosts = file("${path.module}/forgejo_known_hosts")

cluster = {
  # Keep the other cluster settings.
  infra_repo = {
    url  = "ssh://git@forgejo.example.org/ctf/infrastructure.git"
    path = "manifests/example-prod"
  }
}

challenge_repo = "ssh://git@forgejo.example.org/ctf/challenges.git"
```

Use the same URLs and manifest path in the values you render with
`charts/cluster-template`:

```yaml
infra:
  repo: ssh://git@forgejo.example.org/ctf/infrastructure.git
  path: manifests/example-prod
challenges:
  enabled: true
  repo: ssh://git@forgejo.example.org/ctf/challenges.git
```

Argo CD polls Forgejo. For public HTTPS repositories, omit their SSH keys and
use HTTPS clone URLs. Omit the challenge URL and key from OpenTofu when the
challenge repository requires no Argo CD repository registration.

## Hetzner bare-metal workers

Add `bare_metal_nodepools` inside the existing `cluster` object:

```hcl
bare_metal_nodepools = [{
  name = "dedicated"
  servers = [{
    number       = 1111111
    private_ipv4 = "10.0.88.2"
  }]
}]
```

Set `hcloud_robot_user` and `hcloud_robot_password` as module inputs from your
deployment environment. These are Robot web service credentials. The existing
`hetzner_token` continues to authenticate the cloud control planes and network.
Choose a unique address for each server in the default `10.0.88.0/25` vSwitch
subnet. The first usable address is reserved for the gateway. Set
`cluster.hcloud_vswitch_id` to attach to an existing vSwitch or let the module
create one. Set `cluster.bare_metal_config_patches` to apply extra Talos
configuration to all dedicated workers. The upstream module validates the
[full node pool schema](https://github.com/hcloud-k8s/terraform-hcloud-kubernetes/blob/6.4.0/variables.tf#L494)
and handles rescue mode and Talos installation on the specified servers. Use
dedicated machines whose disks can be reprovisioned. You can omit
`cluster.worker_pools` when all workers are dedicated.

The Talos module selects tunnel routing automatically for dedicated workers.
It supplies Cilium, Hubble Relay, and the Hubble UI. Set
`cluster.cilium_helm_values` for overrides such as Cilium Prometheus settings.
[Upstream bare-metal guide](https://github.com/hcloud-k8s/terraform-hcloud-kubernetes/tree/6.4.0#bare-metal-server)

When Berg is enabled, OpenTofu labels configured bare-metal pools with both
`bergctf.io/kvm=true` and `kvm=true`. The cluster chart installs the KVM device
plugin only on those nodes. KVM challenge containers must request the extended
resource:

```yaml
containers:
  - hostname: vm
    image: example/kvm-challenge:latest
    resourceRequests:
      nfits.de/devices-kvm: "1"
```

The Berg controller adds `kvm=true` and a `dedicated=kvm:NoSchedule`
toleration to KVM challenge pods. The cluster admission policy also adds the
`bergctf.io/kvm=true` selector. Ordinary challenge pods are unaffected.

## Gateway

The cluster chart deploys kgateway and a shared Gateway named `gw-berg` in the
`berg` namespace. The Argo CD Helm release attaches its own HTTPRoute to that
Gateway. Point the platform and challenge DNS names at the Gateway's load
balancer. The Gateway serves HTTP on 80, HTTPS on 443, and challenge traffic on
1337 (HTTPS) and 31337 (TLS termination).

On Hetzner, enable the load balancer annotations and PROXY protocol together:

```yaml
gateway:
  hetzner:
    enabled: true
    # Optional display name. Defaults to gateway.<cluster domain>.
    loadBalancerName: lb.prod.example.org
```

The display name is informational. Create DNS records for the platform and
challenge names yourself, or opt in to External DNS.

With cert-manager enabled, the chart requests the Gateway certificate through
its configured ClusterIssuer. The Gateway reads the TLS Secret named by
`gateway.tlsSecretName` (default `berg-gateway-tls`).

To use a certificate managed outside the cluster, disable cert-manager in both
OpenTofu and chart values, then create a Kubernetes TLS Secret in the `berg`
namespace before the Gateway starts. Set `gateway.tlsSecretName` to that
Secret name if it is not `berg-gateway-tls`:

```hcl
cert_manager = { enabled = false }
```

```yaml
certManager:
  enabled: false
gateway:
  tlsSecretName: existing-gateway-cert
```

The Secret must have type `kubernetes.io/tls` and contain `tls.crt` and
`tls.key`. The same Secret is referenced by the platform HTTPS, challenge
HTTPS, and challenge TLS listeners.

To serve additional TLS certificates by SNI on the main Berg HTTPS listener,
list their Secret names under `gateway.additionalTlsSecrets`. The Secrets must
also be in the `berg` namespace:

```yaml
gateway:
  tlsSecretName: berg-gateway-tls
  additionalTlsSecrets:
    - other-domain-tls
    - another-domain-tls
```

## Berg teams and Discord access

Enable team mode with this chart value:

```yaml
berg:
  ctf:
    teams: true
```

To let anyone with a Discord account sign up, while granting admin access to
members of a Discord role, disable Authentik OIDC and enable Berg direct
Discord integration. Leave the player guild and role IDs at `"0"` so there is
no player-role restriction; configure only the admin guild and role IDs:

```yaml
berg:
  oidc:
    enabled: false
  discordAuth:
    enabled: true
    botTokenEnabled: true
    playerGuildId: "0"
    playerRoleId: "0"
    adminGuildId: "YOUR_DISCORD_GUILD_ID"
    adminRoleId: "YOUR_ADMIN_ROLE_ID"
  ctf:
    teams: true # optional; omit or set false for individual players
```

Pass the credentials and enable Berg in the existing infrastructure module
call (merge these inputs with its other settings):

```hcl
berg = {
  enabled           = true
  challenge_repo    = var.challenge_repo
  discord_bot_token = var.discord_bot_token
}
berg_registry_username = var.ghcr_username
berg_registry_password = var.ghcr_token
discord_client_id     = var.discord_client_id
discord_client_secret = var.discord_client_secret
```

OpenTofu builds the `kubernetes.io/dockerconfigjson` Secret for `ghcr.io`
from the registry username and password/token. The password input is marked
sensitive. For a prebuilt, base64-encoded Docker config, you can continue to
pass it through `berg.pull_secret` instead.

Set the Discord OAuth application redirect URI to
`https://<berg-domain>/api/openid/federation-callback`. Give the bot access to
the admin guild so Berg can check role membership. In OpenTofu, set
`berg.enabled = true`, `discord_client_id`, `discord_client_secret`, and
`berg.discord_bot_token`; the token is needed for Discord role checks.
`playerGuildId` and `playerRoleId` remain `"0"` so joining the admin guild or
holding its admin role is not required to register as a player. See Berg’s
[Discord integration guide](https://bergctf.github.io/platform/discord/) for
the Discord application and bot setup.

## DNS and certificates

Choose one of these setups for DNS records and ACME DNS-01. In every setup,
`cluster.infra_repo.path` must point to the rendered chart values and
applications.

### Manually managed DNS with a custom DNS-01 provider

Create the platform and challenge DNS records yourself, pointing them at the
Gateway load balancer. External DNS stays off. For DNS-01, install your DNS
provider's cert-manager webhook and configure its `groupName`, `solverName`,
and provider-specific `config` in the ClusterIssuer using the
[cert-manager webhook solver format](https://cert-manager.io/docs/configuration/acme/dns01/webhook/).
This chart does not install arbitrary DNS webhooks; it includes the Hetzner
webhook only.

OpenTofu inputs:

```hcl
cert_manager = {
  enabled     = true
  dns_resolver = { enabled = false }
}
external_dns = { enabled = false }
```

Rendered chart values (replace the webhook fields with those required by your
provider):

```yaml
certManager:
  enabled: true
  defaultClusterIssuer: letsencrypt-prod-dns
  clusterIssuers:
    - name: letsencrypt-prod-dns
      spec:
        acme:
          email: admin@example.org
          server: https://acme-v02.api.letsencrypt.org/directory
          privateKeySecretRef:
            name: letsencrypt-prod-dns
          solvers:
            - dns01:
                webhook:
                  groupName: acme.example.org
                  solverName: my-dns-provider
                  config: {}
dns:
  externalDnsEnabled: false
```

The webhook creates the `_acme-challenge` TXT records for cert-manager. If you
mean to perform DNS-01 challenges entirely by hand, cert-manager's automated
ClusterIssuer flow is not suitable; issue the certificate separately and
provide the `berg-gateway-tls` Secret yourself.

### Cloudflare DNS with External DNS and DNS-01

Set `dns_api_token` to a Cloudflare API token that can edit the required zone.
OpenTofu seeds it into both add-on namespaces when enabled:

```hcl
dns_api_token = var.cloudflare_dns_token
cert_manager  = { enabled = true, dns_resolver = { enabled = true } }
external_dns  = { enabled = true }
```

Rendered chart values:

```yaml
certManager:
  enabled: true
  defaultClusterIssuer: letsencrypt-prod-dns
  clusterIssuers:
    - name: letsencrypt-prod-dns
      spec:
        acme:
          email: admin@example.org
          server: https://acme-v02.api.letsencrypt.org/directory
          privateKeySecretRef:
            name: letsencrypt-prod-dns
          solvers:
            - dns01:
                cloudflare:
                  apiTokenSecretRef:
                    name: dns-api-key
                    key: api-token
dns:
  provider: cloudflare
  externalDnsEnabled: true
```

### Hetzner DNS with External DNS and DNS-01

Set `dns_api_token` to a Hetzner Cloud API token with DNS write access. The
chart installs its Hetzner External DNS and cert-manager webhooks when
`dns.provider` is `hetzner`:

```hcl
dns_api_token = var.hetzner_dns_token
cert_manager  = { enabled = true, dns_resolver = { enabled = true } }
external_dns  = { enabled = true }
```

Rendered chart values:

```yaml
certManager:
  enabled: true
  defaultClusterIssuer: letsencrypt-prod-dns
  clusterIssuers:
    - name: letsencrypt-prod-dns
      spec:
        acme:
          email: admin@example.org
          server: https://acme-v02.api.letsencrypt.org/directory
          privateKeySecretRef:
            name: letsencrypt-prod-dns
          solvers:
            - dns01:
                webhook:
                  groupName: acme.hetzner.com
                  solverName: hetzner
                  config:
                    tokenSecretKeyRef:
                      name: dns-api-key
                      key: api-token
dns:
  provider: hetzner
  externalDnsEnabled: true
```

## Seed credentials and add-ons

OpenTofu writes the enabled seed credentials before Argo CD starts. The
cert-manager DNS solver secret is enabled when `dns_api_token` is non-empty;
without a token, that secret is not created. Pass `dns_api_token` into the root
module for Cloudflare or Hetzner DNS integrations and set it through your
deployment secret store. Cert-manager issues the gateway certificate after DNS
validation.
For automated DNS records, set `external_dns.enabled = true` in OpenTofu and
`dns.externalDnsEnabled: true` in the chart. Otherwise, create the application
records manually. Cert-manager still manages its DNS-01 challenge records.
Protect access to the OpenTofu state, which contains the seeded credentials.

Keep workload configuration in the chart. Authentik is enabled by default in
both the cluster chart and bootstrap module. If disabling it, set
`authentik.enabled: false` in chart values and `authentik.enabled = false` in
module inputs. Set
`berg.enabled` and `monitoring.enabled` as module inputs when you use those
features, and pass their credentials through the corresponding inputs.
By default, password authentication enables Authentik's Cloudflare Turnstile
stage. Supply the site and secret keys as sensitive OpenTofu inputs
`authentik_captcha_public_key` and `authentik_captcha_private_key`. Override
this default with `authentik.captcha.enabled`: set it to `false` to disable
CAPTCHA even when password login is enabled, or `true` to enable CAPTCHA for
Discord-only login. For Discord-only login without CAPTCHA, set it to `false`.
If you supply your own TLS Secret, disable cert-manager in the bootstrap inputs
and chart. If you manage application DNS records yourself, disable
`external_dns`; cert-manager can remain enabled to issue certificates. For
example, to disable both optional chart workloads:

```yaml
berg:
  enabled: false
authentik:
  enabled: false
certManager:
  enabled: false
dns:
  externalDnsEnabled: false
```

The bootstrap module creates these Secrets when their corresponding options
are enabled. It generates the Authentik bootstrap token and OAuth client
secrets, and takes the DNS, registry, backup, and Discord credentials as inputs.

| Feature | Namespace | Secret | Keys |
| --- | --- | --- | --- |
| Berg image pulls | `berg` | `berg-pull-secret` | `.dockerconfigjson` with type `kubernetes.io/dockerconfigjson` |
| Berg OIDC | `berg` | `berg-client-secret` | `clientSecret` |
| Berg Discord | `berg` | `berg-discord-client`; optionally `berg-discord-bot-token` | `clientId`, `clientSecret`; optionally `token` |
| Berg database backups | `berg` | `database-berg-cluster-backup-s3-creds` | `ACCESS_KEY_ID`, `ACCESS_SECRET_KEY` |
| Authentik | `infra-authentik` | `authentik-extra-secret`, `authentik-bootstrap-token` | `secret_key`, optional `email_username`, `email_password`; `token` |
| Authentik database backups | `infra-authentik` | `database-authentik-cluster-backup-s3-creds` | `ACCESS_KEY_ID`, `ACCESS_SECRET_KEY` |
| DNS certificate solver | `infra-cert-manager` | `dns-api-key` | `api-token` |
| External DNS | `infra-external-dns` | `dns-api-key` | `api-token` |
| Argo CD OIDC | `infra-argocd` | `argocd-authentik-secret` | `oidc.authentik.clientSecret` |
| Grafana OIDC | `infra-monitoring` | `auth-generic-oauth-secret` | `client_id`, `client_secret` |
| Discord alerting | `infra-monitoring` | `discord-webhook` | `webhook` |
| Loki and Mimir storage | `infra-logging`, `infra-monitoring` | `loki-objectstorage-credentials`, `mimir-objectstorage-credentials` | `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` |
| Tempo storage | `infra-tracing` | `tracing-objectstorage-credentials` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` |

For Berg's direct Discord login, enable `berg.discordAuth.enabled` in the chart
and set `discord_client_id` and `discord_client_secret` in the OpenTofu inputs.
The OpenTofu `berg.enabled` flag must also be `true`; it creates the `berg`
namespace and gates the client Secret. A Discord bot token is only needed for
guild role checks: set `berg.discordAuth.botTokenEnabled: true` in chart values
and provide `berg.discord_bot_token` in OpenTofu. OpenTofu creates the bot
token Secret only when that token is non-empty. Apply OpenTofu after setting
the credentials so the Secrets exist before Argo CD deploys Berg.

When Authentik is enabled, the root module uses those generated credentials
to configure the OIDC clients once the service is reachable. Argo CD uses the
seeded OIDC client secret, and optional `argocd_helm_values` can override SSO
settings.

To customize Berg's OIDC redirect destinations, set `berg.oidc.redirectUris`
in the `charts/cluster-template` values. If the OAuth callback URL changes,
also list that callback in the OpenTofu `berg.redirect_uris` input so Authentik
accepts it for the Berg provider.
Configure Kubernetes API OIDC only if needed:

```hcl
# In the cluster object
kube_api_oidc_providers = [{
  issuer_url     = "https://idp.prod.example.org/application/o/kubernetes-api/"
  audiences      = ["kubernetes-api"]
  username_claim = "email"
  groups_claim   = "groups"
  groups_prefix  = "oidc:"
}]
```
