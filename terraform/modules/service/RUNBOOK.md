## Runbook for Service Module

### Introduction
This runbook is for the service module which is designed to manage and create service resources in Cloud Foundry. The codebase includes configuration files for local variables, resource definitions, output specifications, and provider requirements. The Terraform state includes the definition of service instances and user-provided services, with conditions on creating service keys, based on various input variables.

### Technical Breakdown

#### 1. Overview of Files

- **main.tf**: Contains Terraform configurations for cloud resources.
- **output.tf**: Contains the outputs that will be presented after Terraform applies.
- **providers.tf**: Lists the providers that Terraform requires, specifying versions.
- **variables.tf**: Defines the variables Terraform will use, including defaults and descriptions.

#### 2. Detailed Technical Writeup

##### Resource Definitions in **main.tf**
The module uses the official `cloudfoundry/cloudfoundry` provider (CF API v3).

- **Managed Service Instances**: `cloudfoundry_service_instance.managed`, with `type = "managed"`. One is created for each service in `env.services` that isn't "user-provided", unless `skip_service_instances` is true. The plan is chosen by name with `service_offering_name` (the service type) and `service_plan_name`. `json_params` becomes the broker `parameters`, which only apply when the instance is created; change an existing instance with `cf update-service -c`.

  ```terraform
  resource "cloudfoundry_service_instance" "managed" {
    for_each              = local.managed
    type                  = "managed"
    service_offering_name = each.value.service_type
    service_plan_name     = each.value.service_plan
    ...
  }
  ```

- **Service Keys**: `cloudfoundry_service_credential_binding.key`, with `type = "key"`, for managed services whose `service_key` is true. The binding resource doesn't expose credentials, so the `cloudfoundry_service_credential_binding_details` data source reads them.

  ```terraform
  resource "cloudfoundry_service_credential_binding" "key" {
    for_each         = local.service_keys
    type             = "key"
    service_instance = cloudfoundry_service_instance.managed[each.key].id
    ...
  }
  ```

- **User-Provided Services**: `cloudfoundry_service_instance.user_provided`, with `type = "user-provided"`. These are created from `local.credentials`, which collects each service's configuration and merges in values from `var.secrets`. The credentials are sent as a JSON string.

  ```terraform
  resource "cloudfoundry_service_instance" "user_provided" {
    for_each    = local.credentials
    type        = "user-provided"
    credentials = jsonencode(try(each.value.credentials, {}))
    ...
  }
  ```

- **migrate-cf-provider.tf**: Temporary. Forgets the community provider's resources during the provider migration (DIGITAL-946).

##### Variables in **variables.tf**
The Terraform variables include detailed settings that govern the deployment of services in Cloud Foundry:
- `cloudfoundry`: The org, space and domains (`id` and `name`) looked up by the calling configuration.
- `env`: An object representing the environment, with settings like the `api_url`, `name_pattern`, `organization`, `services`, and more. `services` is a map holding various details for creating service instances.
- `skip_service_instances`: A boolean that controls whether to skip the creation of service instances for resources marked as non-user-provided.
- `secrets`: A variable to store sensitive data, which is marked as sensitive to prevent leaks.

##### Output in **output.tf**
- `results`: The managed service instances (`instance`), user-provided services (`user_provided`) and service keys (`service_key`). Each service key's `credentials` is a map of strings; values that aren't plain strings, numbers or booleans are JSON-encoded.

##### Providers in **providers.tf**
- Cloud Foundry provider is defined with specific required provider versions for ensuring compatibility and functionality.

### Troubleshooting

#### Common Issues and Solutions
- **Resource Creation Error**: If a certain resource fails to be created, check the `var.env.services` configuration and ensure all required fields are correctly passed.
- **Missing Secrets**: If sensitive information is not encrypted or passed properly, you may encounter failed creations or warnings. Validate the `secrets` variable inputs and the settings around sensitive handling.
- **Provisioning Errors**: If provisioning fails due to Cloud Foundry's side constraints or cloud infrastructure issues, the error message should guide you. Ensure API URLs and permissions are correct.

#### Debugging
- **Terraform Logs**: Use `terraform apply --debug` to inspect detailed logs that can provide insight into what is going wrong during resource creation.
- **Variable Verification**: Verify the input variables are set correctly by running `terraform plan -var-file=<VAR_FILE>` and checking the output.
