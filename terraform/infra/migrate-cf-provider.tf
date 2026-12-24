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
##   - migrate-egress-state.tf (DIGITAL-753), once dev has applied it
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

  ## The same keys as module.applications' app_service_bindings, with the
  ## service instance name to look up.
  migrate_app_bindings = merge(flatten([
    for app_key, app in local.migrate_apps : concat(
      [
        for svc_key, svc in try(local.env.services, {}) : {
          "${app_key}/${svc_key}" = {
            app              = app_key
            service_instance = format(local.env.name_pattern, svc_key)
          }
        } if contains(try(svc.applications, []), app_key)
      ],
      [
        for name in compact(try(app.services_external, [])) : {
          "${app_key}/${name}" = {
            app              = app_key
            service_instance = name
          }
        }
      ]
    )
  ])...)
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

data "cloudfoundry_service_instance" "migrate_bound" {
  for_each = local.migrate_app_bindings

  name  = each.value.service_instance
  space = data.cloudfoundry_space.this.id
}

data "cloudfoundry_service_credential_bindings" "migrate_app" {
  for_each = local.migrate_app_bindings

  app              = data.cloudfoundry_app.migrate[each.value.app].id
  service_instance = data.cloudfoundry_service_instance.migrate_bound[each.key].id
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

## The list carries the (sensitive) credentials, which marks the binding GUID
## sensitive too; an import ID can't be. one() fails the plan if a binding is
## missing, rather than quietly creating it.
import {
  for_each = local.migrate_app_bindings
  to       = module.applications.cloudfoundry_service_credential_binding.app[each.key]
  id       = nonsensitive(one(data.cloudfoundry_service_credential_bindings.migrate_app[each.key].credential_bindings).id)
}
