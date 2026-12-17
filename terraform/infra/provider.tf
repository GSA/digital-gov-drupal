terraform {
  required_providers {
    ## Official Cloud Foundry provider (CF API v3).
    cloudfoundry = {
      source  = "cloudfoundry/cloudfoundry"
      version = "~> 1.19"
    }

    ## The community provider (CF API v2) is kept for one release only, so
    ## OpenTofu can forget the resources it created. See migrate-cf-provider.tf.
    cloudfoundry-community = {
      source  = "cloudfoundry-community/cloudfoundry"
      version = "~> 0.5"
    }
  }
  required_version = "> 1.7"
}

terraform {
  backend "pg" { }
}

provider "cloudfoundry" {
  api_url   = local.env.api_url
  user      = var.cloudgov_username
  password  = var.cloudgov_password
}

provider "cloudfoundry-community" {
  api_url   = local.env.api_url
  user      = var.cloudgov_username
  password  = var.cloudgov_password
}
