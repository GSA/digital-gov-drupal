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

resource "cloudfoundry_route" "app_internal" {
  for_each = {
    for key, value in try(var.env.apps, {}) : key => value
    if !value.public_route && try(value.port, -1) != -1
  }

  domain = var.cloudfoundry.domain_internal.id
  space  = var.cloudfoundry.space.id
  host   = format(var.env.name_pattern, each.key)

  destinations = [
    {
      app_id = cloudfoundry_app.app[each.key].id
    }
  ]
}
