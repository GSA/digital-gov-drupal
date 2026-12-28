## DIGITAL-753: one-release bridge from the old terraform/egress root
## configuration into this one.
##
## The first version of this work ran as its own root configuration, with state
## in the terraform_remote_state_egress schema, and was applied to dev. These
## imports adopt the objects it created, so this configuration doesn't try to
## create them again under the same names. Each import only happens when the
## object exists, so spaces that never had a proxy are unaffected.
##
## Not imported, on purpose:
##   - the random_password/random_uuid credentials, whose import IDs are the
##     secret values. The first apply generates new ones, so dev's proxy
##     credentials rotate once; the CMS picks them up when deploy-app pushes
##     it in the same run.
##   - the CMS-to-proxy network policy, which the provider can't import. It now
##     comes from `cf add-network-policy` in cloud-gov-deploy.sh, which leaves
##     the existing identical policy as it is.
##
## Remove this file together with migrate-cf-provider.tf once dev has applied
## it. After that the terraform_remote_state_egress schema in the backend can be
## dropped. Never run the old configuration again.

data "cloudfoundry_apps" "migrate_egress" {
  count = local.egress_enabled ? 1 : 0

  name  = format(local.env.name_pattern, "proxy")
  space = data.cloudfoundry_space.egress[0].id
}

data "cloudfoundry_routes" "migrate_egress" {
  count = local.egress_enabled ? 1 : 0

  domain = data.cloudfoundry_domain.internal.id
  space  = data.cloudfoundry_space.egress[0].id
  host   = format(local.env.name_pattern, "proxy")
}

data "cloudfoundry_service_instances" "migrate_egress" {
  for_each = local.egress_active_clients

  name  = format(local.env.name_pattern, "egress-${each.key}")
  space = data.cloudfoundry_space.this.id
}

import {
  for_each = { for app in try(data.cloudfoundry_apps.migrate_egress[0].apps, []) : "proxy" => app.id }
  to       = module.egress_proxy[0].cloudfoundry_app.egress_app
  id       = each.value
}

import {
  for_each = { for route in try(data.cloudfoundry_routes.migrate_egress[0].routes, []) : "proxy" => route.id }
  to       = module.egress_proxy[0].cloudfoundry_route.egress_route
  id       = each.value
}

import {
  for_each = {
    for key, found in data.cloudfoundry_service_instances.migrate_egress : key => one(found.service_instances).id
    if length(found.service_instances) > 0
  }
  to = cloudfoundry_service_instance.egress[each.key]
  id = each.value
}
