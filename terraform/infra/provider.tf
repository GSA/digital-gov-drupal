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
  ## The cg-egress-proxy module (egress.tf) needs OpenTofu 1.10 or later. The
  ## tf-bastion's version is OPENTOFU_VERSION in ../bootstrap/locals.tf.
  required_version = ">= 1.10"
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
