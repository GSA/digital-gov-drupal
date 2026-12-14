## DIGITAL-946: one-release bridge from the community Cloud Foundry provider
## (cloudfoundry-community/cloudfoundry, CF API v2) to the official one
## (cloudfoundry/cloudfoundry, CF API v3).
##
## The `removed` blocks in modules/*/migrate-cf-provider.tf forget the
## community provider's resources without touching Cloud Foundry. The import
## blocks below adopt the same Cloud Foundry objects at their new addresses,
## looking up their GUIDs by name.
##
## The deploy workflow's plan guard fails the run if the plan would delete or
## replace anything, so check that each workspace's plan only imports, forgets
## and updates in place.
##
## Once dev, staging and prod have all applied this, remove in one change:
##   - this file
##   - terraform/bootstrap/migrate-cf-provider.tf
##   - modules/application/migrate-cf-provider.tf
##   - modules/service/migrate-cf-provider.tf
##   - the cloudfoundry-community provider in every provider(s).tf and
##     .terraform.lock.hcl
##
## The lookups need every object to exist already, so this file can't be used
## to build a brand-new space.

locals {
  migrate_apps = try(local.env.apps, {})

  migrate_managed_services = {
    for key, value in try(local.env.services, {}) : key => value
    if value.service_type != "user-provided"
  }

  migrate_user_provided_services = {
    for key, value in try(local.env.services, {}) : key => value
    if value.service_type == "user-provided"
  }

  migrate_service_keys = {
    for key, value in local.migrate_managed_services : key => value
    if try(value.service_key, true)
  }

  migrate_external_routes = {
    for key, value in local.migrate_apps : key => value
    if try(value.public_route, false) && try(value.port, -1) != -1
  }

  migrate_internal_routes = {
    for key, value in local.migrate_apps : key => value
    if !try(value.public_route, false) && try(value.port, -1) != -1
  }
}

data "cloudfoundry_app" "migrate" {
  for_each = local.migrate_apps

  name       = format(local.env.name_pattern, each.key)
  org_name   = data.cloudfoundry_org.this.name
  space_name = data.cloudfoundry_space.this.name
}

data "cloudfoundry_service_instance" "migrate" {
  for_each = try(local.env.services, {})

  name  = format(local.env.name_pattern, each.key)
  space = data.cloudfoundry_space.this.id
}

data "cloudfoundry_service_credential_binding_details" "migrate" {
  for_each = local.migrate_service_keys

  type             = "key"
  name             = format("%s-%s-%s", format(local.env.name_pattern, each.key), each.key, "svckey")
  service_instance = data.cloudfoundry_service_instance.migrate[each.key].id
}

data "cloudfoundry_route" "migrate_external" {
  for_each = local.migrate_external_routes

  domain = data.cloudfoundry_domain.external.id
  space  = data.cloudfoundry_space.this.id
  host   = format(local.env.name_pattern, each.key)
}

data "cloudfoundry_route" "migrate_internal" {
  for_each = local.migrate_internal_routes

  domain = data.cloudfoundry_domain.internal.id
  space  = data.cloudfoundry_space.this.id
  host   = format(local.env.name_pattern, each.key)
}

import {
  for_each = local.migrate_apps
  to       = module.applications.cloudfoundry_app.app[each.key]
  id       = data.cloudfoundry_app.migrate[each.key].id
}

import {
  for_each = local.migrate_external_routes
  to       = module.applications.cloudfoundry_route.app_external[each.key]
  id       = one(data.cloudfoundry_route.migrate_external[each.key].routes).id
}

import {
  for_each = local.migrate_internal_routes
  to       = module.applications.cloudfoundry_route.app_internal[each.key]
  id       = one(data.cloudfoundry_route.migrate_internal[each.key].routes).id
}

import {
  for_each = local.migrate_managed_services
  to       = module.services.cloudfoundry_service_instance.managed[each.key]
  id       = data.cloudfoundry_service_instance.migrate[each.key].id
}

import {
  for_each = local.migrate_service_keys
  to       = module.services.cloudfoundry_service_credential_binding.key[each.key]
  id       = data.cloudfoundry_service_credential_binding_details.migrate[each.key].id
}

import {
  for_each = local.migrate_user_provided_services
  to       = module.secrets.cloudfoundry_service_instance.user_provided[each.key]
  id       = data.cloudfoundry_service_instance.migrate[each.key].id
}
