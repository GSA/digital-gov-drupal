## DIGITAL-946: forget the resources the community Cloud Foundry provider
## created, without destroying them in Cloud Foundry. The root configuration
## imports the same objects at their new addresses (see
## terraform/infra/migrate-cf-provider.tf). OpenTofu 1.8 `removed` blocks only
## forget; they never destroy.
##
## Delete this file once every workspace has applied the migration.

removed {
  from = cloudfoundry_service_instance.this
}

removed {
  from = cloudfoundry_service_key.this
}

removed {
  from = cloudfoundry_user_provided_service.this
}
