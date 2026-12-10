#!/bin/bash

## Shared helpers for working with Cloud Foundry S3 service credentials.
## Intended to be sourced by other pipeline scripts.

## A per-process-invocation suffix, computed once when this file is sourced
## (i.e. in the caller's shell). Subshells -- including the process
## substitution used to capture get_s3_credentials output -- inherit this
## value, so get_s3_credentials and delete_s3_credentials always agree on the
## key name within one invocation, while separate invocations (e.g. the
## parallel storage/static backup jobs that both key the same backup bucket)
## get distinct names and never delete each other's keys.
S3_TMP_KEY_SUFFIX="${S3_TMP_KEY_SUFFIX:-$$-${RANDOM}}"

## Build the temporary service key name for a given service instance.
s3_temp_key_name() {
  echo "tmp-key-$1-${S3_TMP_KEY_SUFFIX}"
}

## Registry of service instances this process has created temp keys for, so an
## EXIT trap can remove them even if the caller is interrupted (Ctrl-C) or aborts
## under `set -e`. Without this, failed/cancelled runs leak service keys, which
## accumulate against the bucket's key quota and eventually cause new keys to
## fail authorization (AccessDenied on GetObject).
S3_CLEANUP_SERVICES=()

## Remove every temp key created during this invocation. Safe to call repeatedly.
## Always returns 0: it runs from an EXIT trap, and the pipeline sources these
## scripts under `bash -e`, so a failing last command here would turn a
## successful run into a failed one.
s3_cleanup_temp_keys() {
  local svc
  for svc in "${S3_CLEANUP_SERVICES[@]:-}"; do
    if [[ -n "${svc}" ]]; then
      delete_s3_credentials "${svc}"
    fi
  done
  return 0
}

## Register a service for automatic temp-key cleanup on process exit. Call this
## (from the caller's shell, not a subshell) before/around get_s3_credentials.
s3_autoclean_on_exit() {
  S3_CLEANUP_SERVICES+=("$1")
  trap 's3_cleanup_temp_keys' EXIT INT TERM
}

## Create a temporary service key for an S3 service and echo its credentials as
## space separated values: <access_key> <secret_key> <bucket> <region>
get_s3_credentials() {
  local service_instance_name="$1"
  local key_name
  key_name="$(s3_temp_key_name "${service_instance_name}")"

  ## `|| true` on the cf calls: callers run this inside a process substitution
  ## which inherits `set -e`, so an unguarded cf failure (e.g. expired auth
  ## token) would kill the subshell silently. Let the failure flow through to
  ## empty/null credentials, which callers can check and report clearly.
  cf delete-service-key "${service_instance_name}" "${key_name}" -f >/dev/null 2>&1 || true
  cf create-service-key "${service_instance_name}" "${key_name}" >/dev/null 2>&1 || true

  local s3_credentials
  s3_credentials=$(cf service-key "${service_instance_name}" "${key_name}" 2>/dev/null | tail -n +2 || true)

  local access_key secret_key bucket region
  access_key=$(echo "${s3_credentials}" | jq -r '.credentials.access_key_id')
  secret_key=$(echo "${s3_credentials}" | jq -r '.credentials.secret_access_key')
  bucket=$(echo "${s3_credentials}" | jq -r '.credentials.bucket')
  region=$(echo "${s3_credentials}" | jq -r '.credentials.region')

  echo "${access_key} ${secret_key} ${bucket} ${region}"
}

## Delete a temporary service key created by get_s3_credentials.
delete_s3_credentials() {
  local service_instance_name="$1"
  local key_name
  key_name="$(s3_temp_key_name "${service_instance_name}")"
  cf delete-service-key "${service_instance_name}" "${key_name}" -f >/dev/null 2>&1 || true
}

## Check the values read from get_s3_credentials. A failed cf call there yields
## empty or "null" values rather than an error, so check before using them.
## Usage: s3_require_credentials <service> <access_key> <secret_key> <bucket> <region>
## Never prints the values themselves.
s3_require_credentials() {
  local service_instance_name="$1"
  shift
  local value
  for value in "$@"; do
    if [[ -z "${value}" || "${value}" == "null" ]]; then
      echo "Error: could not read S3 credentials for service '${service_instance_name}'." >&2
      echo "Check that the service exists in this space and that the cf session is valid." >&2
      return 1
    fi
  done
}

## Run a command up to <attempts> times, <delay> seconds apart.
## Usage: s3_retry <attempts> <delay> <command> [args...]
s3_retry() {
  local attempts="$1" delay="$2"
  shift 2
  local n=1
  until "$@"; do
    if (( n >= attempts )); then
      echo "Error: failed after ${attempts} attempts: $1 $2 $3" >&2
      return 1
    fi
    echo "Attempt ${n}/${attempts} failed; retrying in ${delay}s..."
    sleep "${delay}"
    n=$((n + 1))
  done
}

## A newly created service key can take a little while before S3 accepts it
## (the first request fails with 403/InvalidAccessKeyId). Poll the bucket until
## the key works. Expects the AWS_* credentials in the environment.
## Usage: s3_wait_for_access <bucket> [attempts=12] [delay=10]
s3_wait_for_access() {
  local bucket="$1" attempts="${2:-12}" delay="${3:-10}"
  local n=1 output
  until output=$(aws s3api head-bucket --bucket "${bucket}" 2>&1 >/dev/null); do
    if (( n >= attempts )); then
      echo "Error: S3 still rejects the new credentials after ${attempts} attempts:" >&2
      echo "${output}" >&2
      return 1
    fi
    echo "Waiting for S3 to accept the new credentials (${n}/${attempts})..."
    sleep "${delay}"
    n=$((n + 1))
  done
}
