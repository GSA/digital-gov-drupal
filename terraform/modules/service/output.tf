output "results" {
  value = {
    instance      = cloudfoundry_service_instance.managed
    user_provided = cloudfoundry_service_instance.user_provided

    ## Credentials come back as JSON whose values may be numbers, lists or
    ## objects; callers expect map(string), so anything that isn't a plain
    ## value is JSON-encoded.
    service_key = {
      for key, value in data.cloudfoundry_service_credential_binding_details.key : key => {
        id               = value.id
        name             = value.name
        service_instance = value.service_instance
        credentials = {
          for name, item in jsondecode(value.credential_binding).credentials :
          name => can(tostring(item)) ? tostring(item) : jsonencode(item)
        }
      }
    }
  }
}
