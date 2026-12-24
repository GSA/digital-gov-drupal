#!/bin/bash

mv manifest.yml manifest.tmp

# Convert to uppercase
CF_SPACE_UPPER=${CF_SPACE^^}

DRUSH_OPTIONS_URI_VAR_NAME="${CF_SPACE_UPPER}_CMS_URL"
export DRUSH_OPTIONS_URI="${!DRUSH_OPTIONS_URI_VAR_NAME}"

STATIC_URI_VAR_NAME="${CF_SPACE_UPPER}_STATIC_URL"
export STATIC_URI="${!STATIC_URI_VAR_NAME}"

CMS_URI_VAR_NAME="${CF_SPACE_UPPER}_CMS_URL"
export CMS_URI="${!CMS_URI_VAR_NAME}"

STATIC_FQDN=$(echo "${STATIC_URI}" | sed -E 's/^\s*.*:\/\///g')
CMS_FQDN=$(echo "${CMS_URI}" | sed -E 's/^\s*.*:\/\///g')

## Bind the cache service only when it exists and its last operation
## succeeded; otherwise the placeholder stays a comment so the app still
## deploys without a cache service (Drupal falls back to the database cache).
if cf service "${PROJECT}-cache-${CF_SPACE}" 2>/dev/null | grep -qi "succeeded"; then
  sed "s|# CACHE_SERVICE_BINDING|- \${PROJECT}-cache-\${CF_SPACE}|" manifest.tmp > manifest.bind.tmp
  mv manifest.bind.tmp manifest.tmp
fi

## Egress proxy (terraform/infra/egress.tf), only in spaces that have one.
## Binds the credentials and lets the app reach the proxy in shared-egress.
## The policy goes in before the push so new instances can use the proxy as
## they start; an app's first deploy gets it after the push instead.
egress_network_policy() {
  cf add-network-policy "${PROJECT}-${APP_NAME}-${CF_SPACE}" "${PROJECT}-proxy-${CF_SPACE}" -s shared-egress --protocol tcp --port 61443
}
if cf service "${PROJECT}-egress-cms-${CF_SPACE}" >/dev/null 2>&1; then
  sed "s|# EGRESS_SERVICE_BINDING|- \${PROJECT}-egress-cms-\${CF_SPACE}|" manifest.tmp > manifest.bind.tmp
  mv manifest.bind.tmp manifest.tmp
  egress_network_policy >/dev/null 2>&1 || egress_policy_after_push=1
fi

envsubst < manifest.tmp > manifest.yml
cat manifest.tmp
cat manifest.yml

cf push --strategy rolling

if [ -n "${egress_policy_after_push:-}" ]; then
  egress_network_policy
fi

cf add-network-policy "${PROJECT}-${APP_NAME}-${CF_SPACE}" "${PROJECT}-${WAF_NAME}-${CF_SPACE}" -s "${CF_SPACE}" --protocol tcp --port "${BUILDPACK_PORT}"
cf add-network-policy "${PROJECT}-${WAF_NAME}-${CF_SPACE}" "${PROJECT}-${APP_NAME}-${CF_SPACE}" -s "${CF_SPACE}" --protocol tcp --port "${BUILDPACK_PORT}"

echo "Exporting routes for ${CF_SPACE}..."
{
  if [ "${CF_SPACE_UPPER}" = "PROD" ]; then
    cf map-route "${PROJECT}-${WAF_NAME}-${CF_SPACE}" "${CMS_FQDN}" --app-protocol http1 || true
    cf map-route "${PROJECT}-${WAF_NAME}-${CF_SPACE}" "${STATIC_FQDN}" --app-protocol http1 || true
  else
    cf map-route "${PROJECT}-${WAF_NAME}-${CF_SPACE}" app.cloud.gov --hostname "${PROJECT}-${STATIC_NAME}-${CF_SPACE}" --app-protocol http1 || true
    cf map-route "${PROJECT}-${WAF_NAME}-${CF_SPACE}" app.cloud.gov --hostname "${PROJECT}-${APP_NAME}-${CF_SPACE}" --app-protocol http1  || true
  fi
}