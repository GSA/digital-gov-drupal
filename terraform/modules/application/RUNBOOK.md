## Runbook for Applications Module

### Introduction

This module deploys Cloud Foundry applications with the official `cloudfoundry/cloudfoundry` provider (CF API v3), along with their service bindings and routes. Network policies between the WAF and Drupal aren't managed here; `scripts/pipeline/cloud-gov-deploy.sh` adds them with `cf add-network-policy`.

### Technical Breakdown

#### 1. Overview of Files

- **main.tf**: Renders templated files, zips each application's source and creates the `cloudfoundry_app` resources.
- **routes.tf**: Creates external (`app.cloud.gov`) and internal (`apps.internal`) routes.
- **outputs.tf**: Outputs the applications and their endpoints.
- **variables.tf**: Defines the module's inputs.
- **migrate-cf-provider.tf**: Temporary. Forgets the community provider's resources during the provider migration (DIGITAL-946).

#### 2. Detailed Technical Writeup

- **Application Resource Creation**:

  For each application in `var.env.apps`, `main.tf` creates a `cloudfoundry_app`. The provider needs the org and space by name, and memory and disk sizes as strings with a unit:

  ```tf
  resource "cloudfoundry_app" "app" {
    for_each   = { for key, value in try(var.env.apps, {}) : key => value }
    name       = format(var.env.name_pattern, each.key)
    org_name   = var.cloudfoundry.organization.name
    space_name = var.cloudfoundry.space.name
    memory     = "${try(each.value.memory, try(var.env.defaults.memory, 64))}M"
    ...
    strategy   = coalesce(try(each.value.strategy, null), try(var.env.defaults.strategy, null), "none")
    timeout    = try(each.value.health_check_timeout, try(var.env.defaults.health_check_timeout, 180))
  }
  ```

  `timeout` is the health check timeout. `strategy` can be `none`, `rolling` or `blue-green`.

- **Service Bindings**:

  An application is bound to every service in `var.env.services` that lists it in `applications`, plus the service instances named in its own `services_external` (looked up by name in the space). Each binding is a separate resource, keyed `<app>/<service key>` or `<app>/<instance name>`:

  ```tf
  resource "cloudfoundry_service_credential_binding" "app" {
    for_each = local.app_service_bindings

    type             = "app"
    app              = cloudfoundry_app.app[each.value.app].id
    service_instance = each.value.service_instance

    lifecycle {
      ignore_changes = [app, service_instance]
    }
  }
  ```

  The app resource doesn't set `service_bindings`: the provider destroys and recreates an app when that attribute changes. Adding a service (or an app to a service's `applications`) creates a binding, and removing one deletes it. An app only sees a binding change after a restage (`cf restage`), which the next app deploy does.

- **Route Management**:

  `routes.tf` creates a `cloudfoundry_route` for each application with a `port`. Public applications get an external route; the others get an internal one:

  ```tf
  resource "cloudfoundry_route" "app_external" {
    for_each = { for key, value in try(var.env.apps, {}) : key => value
      if value.public_route && try(value.port, -1) != -1
    }
    domain = var.cloudfoundry.domain_external.id
    space  = var.cloudfoundry.space.id
    host   = format(var.env.name_pattern, each.key)
    destinations = [
      {
        app_id = cloudfoundry_app.app[each.key].id
      }
    ]
  }
  ```

### 3. Troubleshooting

When encountering issues, ensure that the variables (e.g., `var.env`, `var.services`, etc.) are correctly set up in your Terraform configuration. Misconfigured variable inputs can lead to unexpected behavior or failures.

Common issues include:

- **Service Instance Not Found:** Verify that every service named in `services_external` exists in the space.
- **Binding Not Visible to the App:** A new or removed binding only reaches `VCAP_SERVICES` after the app restages (see above).
- **App Recreated:** If a plan shows `cloudfoundry_app` being replaced, the deploy workflow's plan guard stops the run. Look for the attribute marked `# forces replacement` in the plan output.
