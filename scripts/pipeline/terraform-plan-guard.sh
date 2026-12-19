#!/bin/bash
##
## Fails when a saved OpenTofu plan would delete or replace any resource, so a
## surprise destroy never reaches `tofu apply -auto-approve`.
##
## Usage: terraform-plan-guard.sh <tofu working directory> <plan file>
##
## To apply a plan that deletes on purpose, set the GitHub Actions variable
## TF_ALLOW_DESTROY to "true" for that run, then remove it again.
##
## Runs on the tf-bastion, where tofu and jq are installed.

set -euo pipefail

chdir=$1
planfile=$2

plan_json=$(tofu -chdir="${chdir}" show -json "${planfile}")

echo "Plan summary:"
echo "${plan_json}" | jq -r '
  [.resource_changes[]?
    | select(.change.importing != null or (.change.actions != ["no-op"] and .change.actions != ["read"]))
    | (.change.actions | join("+")) as $actions
    | if .change.importing == null then $actions
      elif $actions == "no-op" then "import"
      else "import, then \($actions)" end]
  | group_by(.) | map("  \(.[0]): \(length)") | .[]'

destroying=$(echo "${plan_json}" | jq -r '
  .resource_changes[]?
  | select(.change.actions | index("delete"))
  | "  \(.address) (\(.change.actions | join(" then ")))"')

if [ -z "${destroying}" ]; then
  echo "Plan guard: nothing will be deleted or replaced."
  exit 0
fi

echo "Plan guard: this plan deletes or replaces:"
echo "${destroying}"

if [ "${TF_ALLOW_DESTROY:-}" = "true" ]; then
  echo "TF_ALLOW_DESTROY is true, so the plan will be applied anyway."
  exit 0
fi

echo "Refusing to apply. If this is intended, set the TF_ALLOW_DESTROY variable to true for one run."
exit 1
