locals {
  credentials = merge(
    flatten([
        for key, value in try(var.env.services,{}) : {
          "${key}" = {
            applications = value.applications
            service_type = value.service_type
            tags = value.tags
            credentials = merge(
              [
                for name in value.credentials : {
                  "${name}" = try(var.secrets[name], null)
                }
              ]
            ...)
          }
       } if !var.skip_user_provided_services &&
            value.service_type == "user-provided"
    ])
  ...)

  managed = {
    for key, value in try(var.env.services, {}) : key => value
    if !var.skip_service_instances &&
       value.service_type != "user-provided"
  }

  service_keys = {
    for key, value in local.managed : key => value
    if try(value.service_key, false)
  }

  # service_accounts = transpose(
  #   merge(
  #     flatten(
  #       [
  #         for service_key, service_value in try(var.env.services, {}) : {
            
  #           nonsensitive(cloudfoundry_service_credential_binding.key[service_key].id) = try(service_value.spaces, [])
  #           } if try(var.env.org_manager, false) && service_value.service_type == "cloud-gov-service-account"
  #       ]
  #     )
  #   ...)
  # )
}

resource "cloudfoundry_service_instance" "managed" {
  for_each = local.managed

  name                  = format(var.env.name_pattern, each.key)
  type                  = "managed"
  space                 = var.cloudfoundry.space.id
  service_offering_name = each.value.service_type
  service_plan_name     = each.value.service_plan
  parameters            = try(each.value.json_params, null)
  tags                  = length(try(each.value.tags, [])) > 0 ? each.value.tags : null

  lifecycle {
    ## The aws-broker can't report an instance's parameters back, so they are
    ## never in state for an imported instance, and OpenTofu would otherwise
    ## send them to the broker again as an update on every run. Parameters
    ## apply when the instance is created; change an existing instance with
    ## `cf update-service -c`.
    ignore_changes = [parameters]
  }
}

## Service keys, so other applications and the pipeline can read credentials.
resource "cloudfoundry_service_credential_binding" "key" {
  for_each = local.service_keys

  type             = "key"
  name             = format("%s-%s-%s", format(var.env.name_pattern, each.key), each.key, "svckey")
  service_instance = cloudfoundry_service_instance.managed[each.key].id
}

## The binding resource doesn't expose credentials; this data source does.
data "cloudfoundry_service_credential_binding_details" "key" {
  for_each = cloudfoundry_service_credential_binding.key

  type             = "key"
  name             = each.value.name
  service_instance = each.value.service_instance
}

resource "cloudfoundry_service_instance" "user_provided" {
  for_each = local.credentials

  name        = format(var.env.name_pattern, each.key)
  type        = "user-provided"
  space       = var.cloudfoundry.space.id
  credentials = jsonencode(try(each.value.credentials, {}))
  tags        = length(try(each.value.tags, [])) > 0 ? each.value.tags : null
}

# resource "cloudfoundry_space_users" "this" {
#   for_each = local.service_accounts
#   space = data.cloudfoundry_space.this[each.key].id

#   developers = each.value

#   force = true
  
# }

# data "cloudfoundry_space" "this" {
#   for_each = toset(keys(local.service_accounts))
#   name  = each.value
#   org   = var.cloudfoundry.organization.id
# }
