## DIGITAL-946: forget the resources the community Cloud Foundry provider
## created, without destroying them in Cloud Foundry. The root configuration
## imports the same objects at their new addresses (see
## terraform/infra/migrate-cf-provider.tf). OpenTofu 1.8 `removed` blocks only
## forget; they never destroy.
##
## The network policies never had instances; WAF <-> Drupal policies are added
## by scripts/pipeline/cloud-gov-deploy.sh.
##
## Delete this file once every workspace has applied the migration.

removed {
  from = cloudfoundry_app.this
}

removed {
  from = cloudfoundry_route.external
}

removed {
  from = cloudfoundry_route.internal
}

removed {
  from = cloudfoundry_network_policy.ingress_proxy
}

removed {
  from = cloudfoundry_network_policy.egress_proxy
}
