#!/bin/bash

## Back up the Cloud.gov database for ${CF_SPACE} and publish it to the backup
## bucket, both as a dated copy and as latest.sql.gz.
##
## This file is *sourced* (not executed) by .github/workflows/daily-backup.yml
## and database-backup-dev.yml, and run by scripts/downsync.sh, so failures are
## raised with `die`, which exits non-zero and fails the workflow step. GitHub
## runs those steps with `bash -eo pipefail`, which a sourced file inherits, so
## everything here, the EXIT trap included, has to hold up under it. Checks
## below are explicit rather than relying on it.
##
## It also runs on developers' computers (via downsync.sh), so it only touches
## what it created: credentials go in a temporary directory, and only the
## tunnel this script started is stopped.
##
## Most command output is routed to /dev/null on purpose: backup.txt holds the
## database credentials and `cf service-key` prints the S3 access keys, and all
## of this runs in a CI log. Do NOT unmute these blocks to debug -- failures are
## surfaced through exit-code checks, and any diagnostic that could quote
## command output is passed through `scrub` first.

## Seconds to wait for the SSH tunnel before giving up. Overridable for tests.
TUNNEL_TIMEOUT="${TUNNEL_TIMEOUT:-180}"

## Real stderr, held open so die/scrub can report from inside the muted blocks.
exec 3>&2

## Values that must never reach the log; appended as they are parsed.
declare -a SECRETS=()

## Redact every known secret from stdin before it is echoed to the log.
scrub() {
  local text s
  text="$(cat)"
  for s in "${SECRETS[@]}"; do
    [[ -n "${s}" ]] && text="${text//"${s}"/***REDACTED***}"
  done
  printf '%s\n' "${text}"
}

die() {
  echo "ERROR: $*" >&3
  exit 1
}

## Stop a process and everything it started, children first. The tunnel is
## `cf`, which runs the service-connect plugin, which may run its own ssh.
kill_tree() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null || true); do
    kill_tree "${child}"
  done
  kill "$1" 2>/dev/null || true
}

## Retry a command up to N times, 10 seconds apart. Progress goes to the real
## stderr so it shows even when the command's own output is muted.
retry() {
  local attempts=$1 n=1
  shift
  until "$@"; do
    if [[ ${n} -ge ${attempts} ]]; then
      return 1
    fi
    echo "Attempt ${n}/${attempts} failed; retrying in 10s..." >&3
    sleep 10
    n=$((n + 1))
  done
}

## Stop the tunnel this script started, and no other.
stop_tunnel() {
  [[ -n "${TUNNEL_PID:-}" ]] || return 0
  kill_tree "${TUNNEL_PID}"
  TUNNEL_PID=""
}

## Prod's space keeps SSH off; turn it back off once the tunnel is up, or from
## the cleanup trap if the script fails first.
close_prod_ssh() {
  [[ -n "${prod_ssh_open:-}" ]] || return 0
  echo "Disabling ssh"
  cf disallow-space-ssh "${CF_SPACE}" || true
  cf disable-ssh "${PROJECT}-${DATABASE_BACKUP_BASTION_NAME}-${CF_SPACE}" || true
  prod_ssh_open=""
}

## Wait for the tunnel to finish connecting, but do not hang the job forever if
## it never does -- before, a tunnel that never came up spun here indefinitely.
wait_for_tunnel() {
  local waited=0
  until grep -q 'Press Control-C to stop.' backup.txt 2>/dev/null; do
    ## The plugin's own error is on stderr, already in the log; backup.txt is
    ## not echoed because it can hold credentials.
    kill -0 "${TUNNEL_PID}" 2>/dev/null || \
      die "cf connect-to-service exited before the tunnel was ready."
    [[ ${waited} -ge ${TUNNEL_TIMEOUT} ]] && \
      die "Timed out after ${TUNNEL_TIMEOUT}s waiting for the database tunnel."
    echo "Waiting for tunnel..."
    sleep 1
    waited=$((waited + 1))
  done
}

## Drop local credential material and the S3 service key on every exit path,
## including the failures added below: an early exit must never leave a live
## access key or a readable password on the runner.
cleanup() {
  local status=$?
  close_prod_ssh
  stop_tunnel
  rm -f backup.txt
  [[ -n "${MYSQL_DIR:-}" ]] && rm -rf "${MYSQL_DIR}"
  [[ -n "${DUMP_ERR:-}" ]] && rm -f "${DUMP_ERR}"
  if [[ -n "${SERVICE_INSTANCE_NAME:-}" && -n "${KEY_NAME:-}" ]]; then
    cf delete-service-key "${SERVICE_INSTANCE_NAME}" "${KEY_NAME}" -f >/dev/null 2>&1
  fi
  if [[ ${status} -ne 0 && -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::error::Database backup failed (exit code ${status})." >&3
  fi
  exec 3>&-
  return ${status}
}
trap cleanup EXIT

## Fail early and legibly rather than building paths like "backup_.sql".
for required in PROJECT CF_SPACE DATABASE_BACKUP_BASTION_NAME TIMESTAMP; do
  [[ -z "${!required:-}" ]] && die "Required environment variable ${required} is not set."
done

backup_file="backup_${CF_SPACE}.sql"
DUMP_ERR="$(mktemp)"
## mktemp -d creates it readable by this user only.
MYSQL_DIR="$(mktemp -d)"
mysqldump_cnf="${MYSQL_DIR}/mysqldump.cnf"

date

## Enable SSH if in prod. prod_ssh_open lets the cleanup trap disable it again
## if the tunnel never comes up.
if [[ ${CF_SPACE} = "prod" ]]; then
  echo "Enabling ssh"
  prod_ssh_open=1
  cf allow-space-ssh "${CF_SPACE}"
  cf enable-ssh "${PROJECT}-${DATABASE_BACKUP_BASTION_NAME}-${CF_SPACE}"
  cf restart "${PROJECT}-${DATABASE_BACKUP_BASTION_NAME}-${CF_SPACE}"
fi
## Create a tunnel through the application to pull the database. Left
## unchecked: these are idempotent-ish and may report non-zero when ssh is
## already in the requested state; a genuinely broken tunnel surfaces as the
## wait_for_tunnel timeout above.
echo "Creating tunnel to database..."
cf connect-to-service --no-client "${PROJECT}-${DATABASE_BACKUP_BASTION_NAME}-${CF_SPACE}" "${PROJECT}-mysql-${CF_SPACE}" > backup.txt &
TUNNEL_PID=$!

wait_for_tunnel

date

## Disable SSH if in prod -- the existing ssh connection will persist.
close_prod_ssh

## Create variables and credential file for MySQL login.
echo "Backing up '${CF_SPACE}' database..."
{
  host=$(cat backup.txt | grep -i host | awk '{print $2}')
  port=$(cat backup.txt | grep -i port | awk '{print $2}')
  username=$(cat backup.txt | grep -i username | awk '{print $2}')
  password=$(cat backup.txt | grep -i password | awk '{print $2}')
  dbname=$(cat backup.txt | grep -i '^name' | awk '{print $2}')
} >/dev/null 2>&1

## Validated out here rather than inside the muted block, so a parse failure is
## reported instead of producing a mysqldump that silently connects nowhere.
for field in host port username password dbname; do
  [[ -z "${!field}" ]] && die "Could not parse '${field}' from the tunnel output."
done
SECRETS+=("${password}")

{
  echo "[mysqldump]" > "${mysqldump_cnf}"
  echo "user=${username}" >> "${mysqldump_cnf}"
  echo "password=${password}" >> "${mysqldump_cnf}"
  chmod 400 "${mysqldump_cnf}"

  ## Exclude tables without data
  declare -a excluded_tables=(
    "cache_access_policy"
    "cache_bootstrap"
    "cache_config"
    "cache_container"
    "cache_default"
    "cache_discovery"
    "cache_dynamic_page_cache"
    "cache_entity"
    "cache_menu"
    "cache_page"
    "cache_render"
    "cache_tome_static"
    "cache_toolbar"
    "sessions"
    "watchdog"
  )

  ignored_tables_string=''
  for table in "${excluded_tables[@]}"
  do
    ignored_tables_string+=" --ignore-table=${dbname}.${table}"
  done
} >/dev/null 2>&1

## Both dumps send stderr to a file rather than /dev/null so a failure can be
## reported (scrubbed) instead of vanishing. stdout is the dump itself.
## ${ignored_tables_string} is intentionally unquoted: it must word-split into
## separate --ignore-table flags.
echo "Dumping structure..."
if ! mysqldump \
      --defaults-extra-file="${mysqldump_cnf}" \
      --host="${host}" \
      --port="${port}" \
      --protocol=TCP \
      --no-data \
      "${dbname}" > "${backup_file}" 2>"${DUMP_ERR}"; then
  scrub < "${DUMP_ERR}" >&3
  die "mysqldump failed while dumping the schema."
fi

echo "Dumping content..."
if ! mysqldump \
      --defaults-extra-file="${mysqldump_cnf}" \
      --host="${host}" \
      --port="${port}" \
      --protocol=TCP \
      --no-create-info \
      --skip-triggers \
      ${ignored_tables_string} \
      "${dbname}" >> "${backup_file}" 2>"${DUMP_ERR}"; then
  scrub < "${DUMP_ERR}" >&3
  die "mysqldump failed while dumping table content."
fi

## Patch out any MySQL 'SET' commands that require admin. Not `sed -i`, which
## takes different arguments on macOS.
sed 's/^SET /-- &/' "${backup_file}" > "${backup_file}.tmp" \
  && mv "${backup_file}.tmp" "${backup_file}" \
  || die "Failed to patch SET commands out of the dump."

## A dump can be short even when mysqldump reports success -- e.g. a connection
## dropped mid-stream. mysqldump writes a completion trailer as its final line,
## so require it before publishing: without this check a partial dump is
## compressed, uploaded, and overwrites latest.sql.gz, and nothing anywhere
## says so. scripts/refresh-local.sh makes the same check when importing.
if ! tail -5 "${backup_file}" | grep -q '^-- Dump completed'; then
  die "Dump is incomplete (no mysqldump completion marker); refusing to publish it."
fi

date

## Kill the backgrounded SSH tunnel.
echo "Cleaning up old connections..."
stop_tunnel
rm -rf backup.txt "${MYSQL_DIR}"

echo "Compressing '${CF_SPACE}' database..."
mv "${backup_file}" "${TIMESTAMP}.sql" || die "Could not stage the dump for compression."
gzip "${TIMESTAMP}.sql" || die "Failed to compress the dump."
[[ -s "${TIMESTAMP}.sql.gz" ]] || die "Compressed dump is missing or empty."
gzip -t "${TIMESTAMP}.sql.gz" || die "Compressed dump failed its integrity check."
ls -lh "${TIMESTAMP}.sql.gz"

## SERVICE_INSTANCE_NAME/KEY_NAME are set before the key is created so that the
## cleanup trap can revoke it even if a later step exits early.
echo "Setting S3 credentials..."
SERVICE_INSTANCE_NAME="${PROJECT}-backup-${CF_SPACE}"
KEY_NAME="tmp-key-${SERVICE_INSTANCE_NAME}"
## Start from a fresh key; a failed run may have left one behind.
cf delete-service-key "${SERVICE_INSTANCE_NAME}" "${KEY_NAME}" -f >/dev/null 2>&1 || true
{
  cf create-service-key "${SERVICE_INSTANCE_NAME}" "${KEY_NAME}"
} >/dev/null 2>&1 || die "Could not create the S3 service key for the backup bucket."

{
  S3_CREDENTIALS=$(cf service-key "${SERVICE_INSTANCE_NAME}" "${KEY_NAME}" | tail -n +2)

  export AWS_ACCESS_KEY_ID=$(echo "${S3_CREDENTIALS}" | jq -r '.credentials.access_key_id')
  export AWS_SECRET_ACCESS_KEY=$(echo "${S3_CREDENTIALS}" | jq -r '.credentials.secret_access_key')
  export BUCKET_NAME=$(echo "${S3_CREDENTIALS}" | jq -r '.credentials.bucket')
  export AWS_DEFAULT_REGION=$(echo "${S3_CREDENTIALS}" | jq -r '.credentials.region')
} >/dev/null 2>&1

## jq prints the string "null" for a missing key, which would otherwise reach
## the aws CLI as a literal credential and fail confusingly.
for field in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY BUCKET_NAME AWS_DEFAULT_REGION; do
  [[ -z "${!field}" || "${!field}" == "null" ]] && \
    die "Could not read '${field}' from the backup bucket's service key."
done
SECRETS+=("${AWS_SECRET_ACCESS_KEY}")

## Error text is intentionally generic: it must not echo the bucket URL.
## A newly created service key can take a little while before AWS accepts it,
## so the uploads are retried instead of failing on the first attempt. The
## dated path comes from TIMESTAMP so a run that crosses midnight stays in the
## folder its name says.
echo "Saving to backup bucket..."
DATED_PATH="${TIMESTAMP:0:4}/${TIMESTAMP:5:2}/${TIMESTAMP:8:2}/${TIMESTAMP}.sql.gz"
if ! retry 9 aws s3 cp "${TIMESTAMP}.sql.gz" "s3://${BUCKET_NAME}/${DATED_PATH}" \
     --only-show-errors >/dev/null 2>&1; then
  die "Failed to upload the dated backup copy."
fi
## Ordered second on purpose: latest.sql.gz is what refresh-local.sh and the
## restore path consume, so it is only advanced once the dated copy is safe.
if ! retry 3 aws s3 cp "s3://${BUCKET_NAME}/${DATED_PATH}" "s3://${BUCKET_NAME}/latest.sql.gz" \
     --only-show-errors >/dev/null 2>&1; then
  die "Failed to update latest.sql.gz (the dated copy did upload)."
fi
echo "Saved ${DATED_PATH} and latest.sql.gz to the backup bucket."

echo "Deleting s3 credentials (service key)"
cf delete-service-key "${SERVICE_INSTANCE_NAME}" "${KEY_NAME}" -f

date
