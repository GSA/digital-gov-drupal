## Controlled egress proxy (DIGITAL-753).
##
## Deploys the GSA-TTS cg-egress-proxy so applications in this space can reach a
## short allowlist of external hosts without the space holding the
## public_networks_egress security group. See ../docs/egress.MD.
##
## The proxy runs in the shared-egress space, one application per environment.
## Only the workspaces listed in the EGRESS_SPACES repository variable get one;
## everywhere else every resource below has zero instances.

locals {
  ## Environments the proxy is deployed for, from var.egress_spaces. The filter
  ## turns an unset variable into [] rather than [""].
  egress_enabled_workspaces = [
    for workspace in split(" ", trimspace(var.egress_spaces)) : workspace
    if workspace != ""
  ]
  egress_enabled = contains(local.egress_enabled_workspaces, terraform.workspace)

  ## Holds public_networks_egress (running and staging) and is shared by every
  ## environment. Created by hand (it needs OrgManager), so it is only read here.
  egress_space = "shared-egress"

  ## Hosts every client may reach.
  egress_base_allowlist = [
    ## gov-collector.newrelic.com (the PHP agent daemon) and
    ## gov-log-api.newrelic.com.
    "*.newrelic.com",

    ## scripts/bootstrap.sh downloads the AWS CLI on every container start.
    ## It is a CloudFront host, so trusted_local_networks_egress does not
    ## cover it.
    "awscli.amazonaws.com",
  ]

  ## S3 is deliberately absent everywhere: trusted_local_networks_egress already
  ## allows the S3 gateway ranges, so bucket traffic goes direct.

  ## One entry per application that needs outbound access. Each client gets its
  ## own credentials and ACL, and a user-provided service named
  ## digital-gov-egress-<client>-<space> in this space, tagged egress-proxy.
  egress_clients = {
    ## The Drupal CMS (deployed from manifest.yml). Used by the New Relic
    ## daemon (scripts/bootstrap.sh) and Drupal's HTTP client
    ## (settings.cloudgov.php). cloud-gov-deploy.sh binds the service and adds
    ## the network policy to the proxy.
    cms = {
      allowlist = [
        ## GSA Auth. openid_connect builds its endpoints from okta_domain, so
        ## these must match config/sync (preprod) and the production split.
        "auth-preprod.gsa.gov",
        "auth.gsa.gov",

        ## Media oEmbed: the provider list, then YouTube, the only provider
        ## enabled in media.type.video.
        "oembed.com",
        "www.youtube.com",
        "i.ytimg.com",
      ]
    }
  }

  egress_active_clients = local.egress_enabled ? local.egress_clients : {}

  ## Changing this rotates every client's credentials. Restart each client
  ## afterwards; see ../docs/egress.MD for the zero-downtime alternative.
  egress_credential_version = "1"
}

data "cloudfoundry_space" "egress" {
  count = local.egress_enabled ? 1 : 0

  name = local.egress_space
  org  = data.cloudfoundry_org.this.id
}

module "egress_proxy" {
  source = "github.com/GSA-TTS/cg-egress-proxy?ref=v1.1.2"
  count  = local.egress_enabled ? 1 : 0

  cf_org_name = data.cloudfoundry_org.this.name
  cf_egress_space = {
    id   = data.cloudfoundry_space.egress[0].id
    name = data.cloudfoundry_space.egress[0].name
  }

  ## Set explicitly: the module's default (<org>-<space>-<name>) comes to 61 of
  ## the 63 characters a hostname allows.
  name       = format(local.env.name_pattern, "proxy")
  route_host = format(local.env.name_pattern, "proxy")

  instances          = contains(local.production_workspaces, terraform.workspace) ? 2 : 1
  credential_version = local.egress_credential_version

  client_configuration = {
    for name, client in local.egress_active_clients : name => {
      allowlist = concat(local.egress_base_allowlist, try(client.allowlist, []))
      denylist  = try(client.denylist, [])
      ports     = try(client.ports, [443])
    }
  }
}

## Each client's credentials, in this space. A fixed `proxy_uri` key rather
## than the module's json_credentials output, whose shape changes once there is
## a second client. Consumers find the service by its tag, not its name.
resource "cloudfoundry_service_instance" "egress" {
  for_each = local.egress_active_clients

  name  = format(local.env.name_pattern, "egress-${each.key}")
  space = data.cloudfoundry_space.this.id
  type  = "user-provided"
  tags  = ["egress-proxy", terraform.workspace]

  credentials = jsonencode({
    proxy_uri  = module.egress_proxy[0].https_proxy[each.key]
    domain     = module.egress_proxy[0].domain
    https_port = module.egress_proxy[0].https_port
  })
}
