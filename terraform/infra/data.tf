locals {
  cloudfoundry = {
    domain_external = data.cloudfoundry_domain.external
    domain_internal = data.cloudfoundry_domain.internal
    organization    = data.cloudfoundry_org.this
    space           = data.cloudfoundry_space.this
  }
}

data "cloudfoundry_domain" "external" {
  name = local.env.external_domain
}

data "cloudfoundry_domain" "internal" {
  name = local.env.internal_domain
}

data "cloudfoundry_org" "this" {
  name = local.env.organization
}

data "cloudfoundry_space" "this" {
  name = try(local.env.space, terraform.workspace)
  org  = data.cloudfoundry_org.this.id
}
