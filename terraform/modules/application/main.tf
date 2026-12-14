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

  ## Service instances to bind to each application, keyed
  ## "<app key>/<service key>" for services from the calling configuration that
  ## list the app in their `applications`, and "<app key>/<instance name>" for
  ## the app's own services_external.
  app_service_bindings = merge(flatten([
    for app_key, app in try(var.env.apps, {}) : concat(
      [
        for svc_key, svc in try(var.env.services, {}) : {
          "${app_key}/${svc_key}" = {
            app              = app_key
            service_instance = svc.service_type == "user-provided" ? var.services.user_provided[svc_key].id : var.services.instance[svc_key].id
          }
        } if contains(try(svc.applications, []), app_key)
      ],
      [
        for name in compact(try(app.services_external, [])) : {
          "${app_key}/${name}" = {
            app              = app_key
            service_instance = data.cloudfoundry_service_instance.external[name].id
          }
        }
      ]
    )
  ])...)

  ## Service instances named in services_external, looked up once each.
  services_external = toset(flatten([
    for app in try(var.env.apps, {}) : compact(try(app.services_external, []))
  ]))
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
  ## Always set: Cloud Foundry keeps a value even for process health checks,
  ## and the provider rejects an apply that leaves it different from config.
  health_check_invocation_timeout = try(each.value.health_check_invocation_timeout, try(var.env.defaults.health_check_invocation_timeout, 5))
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

  ## service_bindings is left out on purpose: bindings are the
  ## cloudfoundry_service_credential_binding.app resources below. Setting it
  ## here makes any binding difference destroy and recreate the app (upstream
  ## issue #640), and ignore_changes can't stop that: the provider's default
  ## for the nested `params` rebuilds the planned bindings from configuration.
  ## Left unset, the provider keeps whatever bindings the app has.

  depends_on = [
    data.archive_file.this,
  ]
}

## Looks up services_external by name in this space. These are deployed
## outside this configuration (e.g. the bootstrap Terraform backend).
data "cloudfoundry_service_instance" "external" {
  for_each = local.services_external

  name  = each.value
  space = var.cloudfoundry.space.id
}

## Binds each application to its service instances.
resource "cloudfoundry_service_credential_binding" "app" {
  for_each = local.app_service_bindings

  type             = "app"
  app              = cloudfoundry_app.app[each.value.app].id
  service_instance = each.value.service_instance

  lifecycle {
    ## Both attributes force a new binding when they change, and the app's id
    ## reads as unknown whenever the app is updated, so without this every app
    ## deploy would unbind and rebind its services. A binding is created once;
    ## add or remove one by changing the services or services_external
    ## configuration. An app only sees a new binding after a restage.
    ignore_changes = [app, service_instance]
  }
}
