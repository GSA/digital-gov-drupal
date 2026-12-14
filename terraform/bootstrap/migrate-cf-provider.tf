## DIGITAL-946: one-release bridge from the community Cloud Foundry provider
## to the official one. See terraform/infra/migrate-cf-provider.tf for how it
## works and what to remove afterwards.
##
## Bootstrap state is local to whoever last ran it. With that state, the
## `removed` blocks in the modules forget the community provider's resources
## and these imports adopt them at their new addresses. With empty state, the
## `removed` blocks do nothing and the imports adopt the existing tf-bastion and
## Terraform backend instead of trying to create duplicates.
##
## Run `tofu plan` first and check it doesn't delete or replace anything.

locals {
  migrate_env = merge(local.envs.all, local.envs.bootstrap, local.envs[local.production_space])

  migrate_apps = try(local.migrate_env.apps, {})

  migrate_managed_services = {
    for key, value in try(local.env.services, {}) : key => value
    if value.service_type != "user-provided"
  }

  migrate_service_keys = {
    for key, value in local.migrate_managed_services : key => value
    if try(value.service_key, true)
  }

  ## The same keys as module.applications' app_service_bindings (which gets
  ## migrate_env), with the service instance name to look up. module.services
  ## names instances with local.env.
  migrate_app_bindings = merge(flatten([
    for app_key, app in local.migrate_apps : concat(
      [
        for svc_key, svc in try(local.migrate_env.services, {}) : {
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

  name       = format(local.migrate_env.name_pattern, each.key)
  org_name   = data.cloudfoundry_org.this.name
  space_name = data.cloudfoundry_space.this.name
}

data "cloudfoundry_service_instance" "migrate" {
  for_each = local.migrate_managed_services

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

import {
  for_each = local.migrate_apps
  to       = module.applications.cloudfoundry_app.app[each.key]
  id       = data.cloudfoundry_app.migrate[each.key].id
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

## See terraform/infra/migrate-cf-provider.tf for why the ID is nonsensitive().
import {
  for_each = local.migrate_app_bindings
  to       = module.applications.cloudfoundry_service_credential_binding.app[each.key]
  id       = nonsensitive(one(data.cloudfoundry_service_credential_bindings.migrate_app[each.key].credential_bindings).id)
}
