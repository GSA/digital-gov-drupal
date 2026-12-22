<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | > 1.7 |
| <a name="requirement_cloudfoundry"></a> [cloudfoundry](#requirement\_cloudfoundry) | ~> 1.19 |
| <a name="requirement_cloudfoundry-community"></a> [cloudfoundry-community](#requirement\_cloudfoundry-community) | ~> 0.5 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_cloudfoundry"></a> [cloudfoundry](#provider\_cloudfoundry) | 0.53.1 |

## Modules

| Name | Source | Version |
|------|--------|---------|
| <a name="module_applications"></a> [applications](#module\_applications) | ../modules/application | n/a |
| <a name="module_github"></a> [github](#module\_github) | ../modules/github | n/a |
| <a name="module_random"></a> [random](#module\_random) | ../modules/random | n/a |
| <a name="module_services"></a> [services](#module\_services) | ../modules/service | n/a |

## Resources

| Name | Type |
|------|------|
| [cloudfoundry_app.migrate](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/app) | data source |
| [cloudfoundry_domain.external](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/domain) | data source |
| [cloudfoundry_domain.internal](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/domain) | data source |
| [cloudfoundry_org.this](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/org) | data source |
| [cloudfoundry_service_credential_binding_details.migrate](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_credential_binding_details) | data source |
| [cloudfoundry_service_credential_binding_details.pipeline](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_credential_binding_details) | data source |
| [cloudfoundry_service_credential_bindings.migrate_app](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_credential_bindings) | data source |
| [cloudfoundry_service_instance.migrate](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_instance) | data source |
| [cloudfoundry_service_instance.migrate_bound](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_instance) | data source |
| [cloudfoundry_service_instance.pipeline](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/service_instance) | data source |
| [cloudfoundry_space.this](https://registry.terraform.io/providers/cloudfoundry/cloudfoundry/latest/docs/data-sources/space) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_cloudgov_organization"></a> [cloudgov\_organization](#input\_cloudgov\_organization) | The organization for the cloud.gov account. | `string` | n/a | yes |
| <a name="input_cloudgov_password"></a> [cloudgov\_password](#input\_cloudgov\_password) | The password for the cloud.gov account. | `string` | n/a | yes |
| <a name="input_cloudgov_production_space"></a> [cloudgov\_production\_space](#input\_cloudgov\_production\_space) | The production space for the cloud.gov project. | `string` | n/a | yes |
| <a name="input_cloudgov_username"></a> [cloudgov\_username](#input\_cloudgov\_username) | The username for the cloudfoundry account. | `string` | n/a | yes |
| <a name="input_github_organization"></a> [github\_organization](#input\_github\_organization) | The organization to use with GitHub. | `string` | `"GSA"` | no |
| <a name="input_github_token"></a> [github\_token](#input\_github\_token) | The token used authenticate with GitHub. | `string` | n/a | yes |
| <a name="input_gsa_auth_development_key"></a> [gsa\_auth\_development\_key](#input\_gsa\_auth\_development\_key) | The GSA Auth key for development environments. | `string` | n/a | yes |
| <a name="input_gsa_auth_production_key"></a> [gsa\_auth\_production\_key](#input\_gsa\_auth\_production\_key) | The GSA Auth key for production environments. | `string` | n/a | yes |
| <a name="input_mtls_port"></a> [mtls\_port](#input\_mtls\_port) | The default port to direct traffic to. Envoy proxy listens on 61443 and redirects to 8080, which the application should listen on. | `number` | `61443` | no |

## Outputs

No outputs.
<!-- END_TF_DOCS -->