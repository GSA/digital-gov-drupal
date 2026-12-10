#!/bin/bash

## Backs up the contents of an S3 bucket (Drupal public files or the
## statically generated site) into the project's backup S3 bucket.
##
## Usage:
##   FILES_BACKUP_TYPE=<storage|static> source ./scripts/pipeline/files-backup.sh
##
## Required environment variables:
##   PROJECT                The project name (e.g. used to build service names).
##   CF_SPACE               The Cloud Foundry space (e.g. prod, staging, dev).
##   FILES_BACKUP_TYPE      Which source bucket to back up: "storage" or "static".
##   TIMESTAMP              The timestamp used to name the backup archive.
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

if [[ -z "${PROJECT}" || -z "${CF_SPACE}" || -z "${TIMESTAMP}" ]]; then
  echo "Error: PROJECT, CF_SPACE and TIMESTAMP must all be set."
  exit 1
fi

date

## Working directory for the download.
WORK_DIR="files_backup_${FILES_BACKUP_TYPE}"
ARCHIVE_NAME="${TIMESTAMP}.tar.gz"

## Shared helpers: get_s3_credentials, s3_require_credentials,
## s3_wait_for_access, s3_retry, s3_autoclean_on_exit.
source "$(dirname "${BASH_SOURCE[0]}")/s3-credentials.sh"

SOURCE_SERVICE="${PROJECT}-${FILES_BACKUP_TYPE}-${CF_SPACE}"
BACKUP_SERVICE="${PROJECT}-backup-${CF_SPACE}"

## Remove both temporary keys on exit, including when a step below fails.
s3_autoclean_on_exit "${SOURCE_SERVICE}"
s3_autoclean_on_exit "${BACKUP_SERVICE}"

## Run a command with the source or the backup bucket's credentials.
with_source_credentials() {
  AWS_ACCESS_KEY_ID="${SRC_ACCESS_KEY}" \
  AWS_SECRET_ACCESS_KEY="${SRC_SECRET_KEY}" \
  AWS_DEFAULT_REGION="${SRC_REGION}" \
    "$@"
}
with_backup_credentials() {
  AWS_ACCESS_KEY_ID="${BACKUP_ACCESS_KEY}" \
  AWS_SECRET_ACCESS_KEY="${BACKUP_SECRET_KEY}" \
  AWS_DEFAULT_REGION="${BACKUP_REGION}" \
    "$@"
}

echo "Getting '${FILES_BACKUP_TYPE}' bucket credentials..."
read -r SRC_ACCESS_KEY SRC_SECRET_KEY SRC_BUCKET SRC_REGION \
  < <(get_s3_credentials "${SOURCE_SERVICE}") || true
s3_require_credentials "${SOURCE_SERVICE}" \
  "${SRC_ACCESS_KEY}" "${SRC_SECRET_KEY}" "${SRC_BUCKET}" "${SRC_REGION}"
with_source_credentials s3_wait_for_access "${SRC_BUCKET}"

## Drupal writes a regenerable PHP cache into the public files bucket, and it
## does not belong in a backup. settings.cloudgov.php points the 'data' cache
## bin at cache.backend.php; PhpBackend prefixes the bin to "cache_data" and
## PhpStorageFactory defaults its storage to <public files>/php, which the s3fs
## public takeover places in this bucket at cms/public/php. (twig storage is
## already redirected off S3 in settings.cloudgov.php; this bin never was.)
##
## It is currently ~560MB across 73k+ files -- roughly a fifth of the archive --
## with entries dating back to 2025, because nothing prunes it. Note the
## cms/public/ prefix is required: a bare "php/*" pattern matches no keys.
##
## Only the Drupal files bucket has this; "static" is a Tome build, so its sync
## is left unfiltered.
SYNC_EXCLUDES=()
if [[ "${FILES_BACKUP_TYPE}" == "storage" ]]; then
  SYNC_EXCLUDES=(--exclude "cms/public/php/*")
fi

echo "Downloading '${FILES_BACKUP_TYPE}' files from bucket..."
rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}"
## sync only transfers what is missing, so a retry resumes rather than restarts.
with_source_credentials s3_retry 3 30 \
  aws s3 sync "s3://${SRC_BUCKET}" "${WORK_DIR}" "${SYNC_EXCLUDES[@]}" --only-show-errors

## The source credentials are no longer needed.
delete_s3_credentials "${SOURCE_SERVICE}"
echo "Downloaded $(find "${WORK_DIR}" -type f | wc -l | tr -d ' ') files ($(du -sh "${WORK_DIR}" | cut -f1))."

date

echo "Compressing '${FILES_BACKUP_TYPE}' files..."
tar -czf "${ARCHIVE_NAME}" -C "${WORK_DIR}" .
rm -rf "${WORK_DIR}"
gzip -t "${ARCHIVE_NAME}"
ls -lh "${ARCHIVE_NAME}"

echo "Getting backup bucket credentials..."
read -r BACKUP_ACCESS_KEY BACKUP_SECRET_KEY BACKUP_BUCKET BACKUP_REGION \
  < <(get_s3_credentials "${BACKUP_SERVICE}") || true
s3_require_credentials "${BACKUP_SERVICE}" \
  "${BACKUP_ACCESS_KEY}" "${BACKUP_SECRET_KEY}" "${BACKUP_BUCKET}" "${BACKUP_REGION}"
with_backup_credentials s3_wait_for_access "${BACKUP_BUCKET}"

echo "Saving to backup bucket..."
DATED_PATH="${FILES_BACKUP_TYPE}/$(date +%Y)/$(date +%m)/$(date +%d)/${ARCHIVE_NAME}"
LATEST_PATH="${FILES_BACKUP_TYPE}/latest.tar.gz"

## Dated, point-in-time copy.
with_backup_credentials s3_retry 3 30 \
  aws s3 cp "${ARCHIVE_NAME}" "s3://${BACKUP_BUCKET}/${DATED_PATH}" --only-show-errors

## Convenience "latest" copy used by the restore process. Copied within the
## bucket so the archive is uploaded only once.
with_backup_credentials s3_retry 3 30 \
  aws s3 cp "s3://${BACKUP_BUCKET}/${DATED_PATH}" "s3://${BACKUP_BUCKET}/${LATEST_PATH}" --only-show-errors

echo "Saved s3://<backup bucket>/${DATED_PATH} and ${LATEST_PATH}"

echo "Cleaning up..."
delete_s3_credentials "${BACKUP_SERVICE}"
rm -f "${ARCHIVE_NAME}"

echo "Backup of '${FILES_BACKUP_TYPE}' files complete."
date
