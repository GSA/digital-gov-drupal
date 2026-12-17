terraform {
  required_providers {
    cloudfoundry = {
      source  = "cloudfoundry/cloudfoundry"
      version = "~> 1.19"
    }

    ## Only for forgetting the community provider's resources; see
    ## migrate-cf-provider.tf.
    cloudfoundry-community = {
      source  = "cloudfoundry-community/cloudfoundry"
      version = "~> 0.5"
    }
  }
  required_version = "> 1.7"
}
