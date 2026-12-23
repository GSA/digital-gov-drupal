#!/bin/bash

## Restores the contents of a previously backed up S3 archive (Drupal public
## files or the statically generated site) from the project's backup S3 bucket
## back into the live bucket.
##
## Usage:
##   FILES_BACKUP_TYPE=<storage|static> source ./scripts/pipeline/files-restore.sh
##
## Required environment variables:
##   PROJECT                The project name (e.g. used to build service names).
##   CF_SPACE               The Cloud Foundry space (e.g. prod, staging, dev).
##   FILES_BACKUP_TYPE      Which bucket to restore: "storage" or "static".
##
## Optional environment variables:
##   S3_FILE_PATH           Path within the backup bucket to a specific archive.
##                          Defaults to "<type>/latest.tar.gz".
##   BACKUP_SPACE           The space whose backup bucket holds the archive.
##                          Defaults to CF_SPACE; set it to restore another
##                          space's backup (e.g. prod into staging).
##   PUBLIC_FILES_ONLY      If set, a "storage" restore only touches cms/public,
##                          leaving the target's private files alone.
##
## The workflow step sources this under `bash -e -o pipefail`, so any failing
## command ends the step. AWS CLI errors are left visible in the job log
## (--only-show-errors), and the temporary service keys are removed by an EXIT
## trap even when the step fails.

set -e

## Validate the backup type argument.
if [[ "${FILES_BACKUP_TYPE}" != "storage" && "${FILES_BACKUP_TYPE}" != "static" ]]; then
  echo "Error: FILES_BACKUP_TYPE must be set to 'storage' or 'static'."
  exit 1
fi

if [[ -z "${PROJECT}" || -z "${CF_SPACE}" ]]; then
  echo "Error: PROJECT and CF_SPACE must both be set."
  exit 1
fi

date

## Working directory for the extracted archive.
WORK_DIR="files_restore_${FILES_BACKUP_TYPE}"
ARCHIVE_NAME="files_restore_${FILES_BACKUP_TYPE}.tar.gz"

## The archive to restore from, defaulting to the convenience "latest" copy.
BACKUP_FILE="${FILES_BACKUP_TYPE}/latest.tar.gz"
if [[ -n "${S3_FILE_PATH}" ]]; then
  BACKUP_FILE="${S3_FILE_PATH}"
fi

## Shared helpers: get_s3_credentials, s3_require_credentials,
## s3_wait_for_access, s3_retry, s3_autoclean_on_exit.
source "$(dirname "${BASH_SOURCE[0]}")/s3-credentials.sh"

BACKUP_SPACE="${BACKUP_SPACE:-${CF_SPACE}}"

TARGET_SERVICE="${PROJECT}-${FILES_BACKUP_TYPE}-${CF_SPACE}"
BACKUP_SERVICE="${PROJECT}-backup-${BACKUP_SPACE}"

## Remove both temporary keys on exit, including when a step below fails. The
## trap deletes in whichever space is targeted then: a failure while the backup
## key exists happens in the backup's space, and later ones in CF_SPACE.
s3_autoclean_on_exit "${BACKUP_SERVICE}"
s3_autoclean_on_exit "${TARGET_SERVICE}"

## Run a command with the backup or the target bucket's credentials.
with_backup_credentials() {
  AWS_ACCESS_KEY_ID="${BACKUP_ACCESS_KEY}" \
  AWS_SECRET_ACCESS_KEY="${BACKUP_SECRET_KEY}" \
  AWS_DEFAULT_REGION="${BACKUP_REGION}" \
    "$@"
}
with_target_credentials() {
  AWS_ACCESS_KEY_ID="${TARGET_ACCESS_KEY}" \
  AWS_SECRET_ACCESS_KEY="${TARGET_SECRET_KEY}" \
  AWS_DEFAULT_REGION="${TARGET_REGION}" \
    "$@"
}

## Service keys are created in the targeted space, so stay in the backup's
## space while its key exists.
cf target -s "${BACKUP_SPACE}" >/dev/null

echo "Getting backup bucket credentials..."
read -r BACKUP_ACCESS_KEY BACKUP_SECRET_KEY BACKUP_BUCKET BACKUP_REGION \
  < <(get_s3_credentials "${BACKUP_SERVICE}") || true
s3_require_credentials "${BACKUP_SERVICE}" \
  "${BACKUP_ACCESS_KEY}" "${BACKUP_SECRET_KEY}" "${BACKUP_BUCKET}" "${BACKUP_REGION}"
with_backup_credentials s3_wait_for_access "${BACKUP_BUCKET}"

echo "Downloading '${BACKUP_FILE}' from backup bucket..."
rm -rf "${WORK_DIR}" "${ARCHIVE_NAME}"
with_backup_credentials s3_retry 3 30 \
  aws s3 cp "s3://${BACKUP_BUCKET}/${BACKUP_FILE}" "${ARCHIVE_NAME}" --only-show-errors
ls -lh "${ARCHIVE_NAME}"

## The backup credentials are no longer needed.
delete_s3_credentials "${BACKUP_SERVICE}"
cf target -s "${CF_SPACE}" >/dev/null

echo "Extracting archive..."
mkdir -p "${WORK_DIR}"
tar -xzf "${ARCHIVE_NAME}" -C "${WORK_DIR}"
rm -f "${ARCHIVE_NAME}"
echo "Extracted $(find "${WORK_DIR}" -type f | wc -l | tr -d ' ') files ($(du -sh "${WORK_DIR}" | cut -f1))."

date

echo "Getting '${FILES_BACKUP_TYPE}' bucket credentials..."
read -r TARGET_ACCESS_KEY TARGET_SECRET_KEY TARGET_BUCKET TARGET_REGION \
  < <(get_s3_credentials "${TARGET_SERVICE}") || true
s3_require_credentials "${TARGET_SERVICE}" \
  "${TARGET_ACCESS_KEY}" "${TARGET_SECRET_KEY}" "${TARGET_BUCKET}" "${TARGET_REGION}"
with_target_credentials s3_wait_for_access "${TARGET_BUCKET}"

## Match the exclusion in files-backup.sh. New archives no longer contain
## cms/public/php (Drupal's regenerable PhpBackend cache -- see the comment
## there), but every archive taken before that change still does, so restoring
## one would push ~560MB of dead cache files back into the live bucket.
##
## The interaction with --delete is worth knowing: the AWS CLI applies filters
## to the destination listing as well, so excluded keys are not pruned -- the
## bucket's current php cache should be left as-is rather than deleted. That
## specific behaviour is documented but was not verified here (no S3 endpoint
## available), and it is safe either way: if the cache were pruned, Drupal
## regenerates it on demand.
##
## PUBLIC_FILES_ONLY narrows the sync to cms/public by the same mechanism: later
## filters take precedence, so the php exclusion still applies inside it, and
## --delete leaves everything outside it (the target's private files) alone.
RESTORE_FILTERS=()
if [[ "${FILES_BACKUP_TYPE}" == "storage" ]]; then
  if [[ -n "${PUBLIC_FILES_ONLY}" ]]; then
    RESTORE_FILTERS=(--exclude "*" --include "cms/public/*")
  fi
  RESTORE_FILTERS+=(--exclude "cms/public/php/*")
fi

echo "Restoring '${FILES_BACKUP_TYPE}' files to bucket..."
## sync only transfers what differs, so a retry resumes rather than restarts.
with_target_credentials s3_retry 3 30 \
  aws s3 sync "${WORK_DIR}" "s3://${TARGET_BUCKET}" "${RESTORE_FILTERS[@]}" \
    --delete --only-show-errors

echo "Cleaning up..."
delete_s3_credentials "${TARGET_SERVICE}"
rm -rf "${WORK_DIR}"

echo "Restore of '${FILES_BACKUP_TYPE}' files complete."
date
