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
