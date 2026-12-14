locals {
  domains = merge(
    merge(
      flatten([
        for key, value in try(var.env.apps, {}) : {
          "${key}_internal_endpoint" = try(value.public_route, false) ? "${format(var.env.name_pattern, key)}.${var.env.external_domain}" : "${format(var.env.name_pattern, key)}.${var.env.internal_domain}"
        }
      ])
    ...),
     merge(
      flatten([
        for key, value in try(var.env.external_applications, {}) : {
          "${key}_internal_endpoint" = try(value.public_route, false) ? "${format(var.env.name_pattern, key)}.${var.env.external_domain}" : "${format(var.env.name_pattern, key)}.${var.env.internal_domain}"
        }
      ])
    ...)
  )

  service_keys = merge(
    flatten([
      for service_key, service_value in try(var.env.services, {}) : [
        for key, value in try(var.services.service_key[service_key].credentials, {}) : {
          "${service_key}_${key}" = value
        } if try(var.services.service_key[service_key].credentials, null) != null
       ] 
    ])
  ...)

  ## Environment variables for each application.
  environment = {
    for key, value in try(var.env.apps, {}) :
    key => merge(try(value.environment, {}), try(var.additional_environmental_variables, {}))
  }

  ## Names of the service instances to bind to each application: services
  ## from the calling configuration that list the app in their
  ## `applications`, plus the app's own services_external.
  app_service_bindings = {
    for app_key, app in try(var.env.apps, {}) : app_key => distinct(concat(
      [
        for svc_key, svc in try(var.env.services, {}) :
        svc.service_type == "user-provided" ? var.services.user_provided[svc_key].name : var.services.instance[svc_key].name
        if contains(try(svc.applications, []), app_key)
      ],
      compact(try(app.services_external, []))
    ))
  }
}

resource "local_sensitive_file" "this" {
  for_each = { for key, value in flatten([
    for key, value in try(var.env.apps, {}) : [
        for kt, vt in try(value.templates, []) : {
          name = basename(vt.destination)
          source = vt.source
          destination = vt.destination
          vars = value.environment
        }
      ]
    ]) : basename(value.destination) => value
  }
  
  content   = templatefile(
    each.value.source,
    merge(
      var.secrets,
      local.domains,
      local.service_keys,
      each.value.vars
    )
  )
  filename  = each.value.destination
}

data "archive_file" "this" {
  for_each = { 
    for key, value in try(var.env.apps, {}) : key => value
    if try(value.source, null) != null && !endswith(try(value.source, ""), ".zip")
  }
  
  type  = "zip"
  source_dir =  each.value.source
  output_path = "/tmp/${var.env.project}-${each.key}-${terraform.workspace}.zip"

  depends_on = [
    local_sensitive_file.this
  ]
}

resource "cloudfoundry_app" "app" {
  for_each = {
    for key, value in try(var.env.apps, {}) : key => value
  }

  name       = format(var.env.name_pattern, each.key)
  org_name   = var.cloudfoundry.organization.name
  space_name = var.cloudfoundry.space.name

  buildpacks                      = try(each.value.buildpacks, null)
  command                         = try(each.value.command, null)
  disk_quota                      = "${try(each.value.disk_quota, try(var.env.defaults.disk_quota, 1024))}M"
  enable_ssh                      = try(each.value.enable_ssh, try(var.env.defaults.enable_ssh, true))
  environment                     = length(local.environment[each.key]) > 0 ? local.environment[each.key] : null
  health_check_http_endpoint      = try(each.value.health_check_http_endpoint, try(var.env.defaults.health_check_http_endpoint, null))
  health_check_invocation_timeout = try(each.value.health_check_type, try(var.env.defaults.health_check_type, "port")) == "process" ? null : try(each.value.health_check_invocation_timeout, try(var.env.defaults.health_check_invocation_timeout, 5))
  health_check_type               = try(each.value.health_check_type, try(var.env.defaults.health_check_type, "port"))
  instances                       = try(each.value.instances, try(var.env.defaults.instances, 1))
  labels                          = length(try(each.value.labels, {})) > 0 ? each.value.labels : null
  memory                          = "${try(each.value.memory, try(var.env.defaults.memory, 64))}M"
  path                            = endswith(try(each.value.source, ""), ".zip") ? each.value.source : "/tmp/${var.env.project}-${each.key}-${terraform.workspace}.zip"
  source_code_hash                = endswith(try(each.value.source, ""), ".zip") ? filebase64sha256(each.value.source) : data.archive_file.this[each.key].output_base64sha256
  stack                           = try(each.value.stack, try(var.env.defaults.stack, "cflinuxfs4"))
  stopped                         = try(each.value.stopped, try(var.env.defaults.stopped, false))
  strategy                        = coalesce(try(each.value.strategy, null), try(var.env.defaults.strategy, null), "none")

  ## The official provider's timeout is the health check timeout (the
  ## community provider's health_check_timeout). The community provider's
  ## start timeout has no equivalent.
  timeout = try(each.value.health_check_timeout, try(var.env.defaults.health_check_timeout, 180))

  ## The provider takes service instance names. Using the names from
  ## var.services keeps the dependency on the service instances.
  service_bindings = length(local.app_service_bindings[each.key]) > 0 ? [
    for name in local.app_service_bindings[each.key] : { service_instance = name }
  ] : null

  lifecycle {
    ## Any difference in service_bindings makes the provider destroy and
    ## recreate the app (upstream issue #640), and an imported app has no
    ## binding params in state, so the first plan would recreate it. Bindings
    ## apply when an app is created; bind or unbind an existing app with
    ## `cf bind-service` / `cf unbind-service` and restage it.
    ignore_changes = [service_bindings]
  }

  depends_on = [
    data.archive_file.this,
  ]
}
