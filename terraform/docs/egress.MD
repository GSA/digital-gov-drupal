# Controlled egress proxy

Applications in `dev`, `staging` and `prod` reach a short allowlist of external hosts
through the [GSA-TTS cg-egress-proxy](https://github.com/GSA-TTS/cg-egress-proxy), so
those spaces don't need the `public_networks_egress` security group. There's one proxy
app per environment (`digital-gov-proxy-<space>`), and they all run in the
`shared-egress` space, which keeps public egress.

| Piece | Where |
|---|---|
| Proxy app, route, per-client credential service | `terraform/infra/egress.tf` |
| Binding the CMS, CMS → proxy network policy | `scripts/pipeline/cloud-gov-deploy.sh` |
| Removing public egress from the app space | `scripts/pipeline/cloud-gov-egress-asg.sh` |
| New Relic daemon, AWS CLI download | `scripts/bootstrap.sh` |
| Drupal's HTTP client (GSA Auth, oEmbed) | `web/sites/default/settings.cloudgov.php` |

The proxy module needs OpenTofu 1.10 or later. The tf-bastion's version comes from
`OPENTOFU_VERSION` in `terraform/bootstrap/locals.tf`.

## Prerequisites (once per org)

An OrgManager creates the space, gives it public egress on both lifecycles, and gives
the pipeline's service account a role there. The service account script only covers
spaces that existed when it was run.

```bash
cf create-space shared-egress -o "$CF_ORG"
cf bind-security-group public_networks_egress "$CF_ORG" --space shared-egress --lifecycle running
cf bind-security-group public_networks_egress "$CF_ORG" --space shared-egress --lifecycle staging

username=$(cf service-key pipeline pipeline-key | tail -n +3 | jq -r '.credentials.username')
cf set-space-role "$username" "$CF_ORG" shared-egress SpaceDeveloper
```

## Turning it on for an environment

The `EGRESS_SPACES` repository variable is a space-separated list, for example `dev`,
then `dev staging`. Unset means off everywhere. On the next deploy to a listed space:

1. Update Infrastructure builds the proxy and the `digital-gov-egress-cms-<space>`
   credential service.
2. Deploy binds the service to the CMS and adds the network policy to the proxy on 61443.
3. The last deploy step removes `public_networks_egress` from the space's **running**
   lifecycle. The staging lifecycle keeps it, because buildpacks download packages.

The lockdown only happens if the proxy is `STARTED` and the CMS is bound to an
`egress-proxy` service, so editing the variable alone can't lock out a space.

Security group changes take a few minutes to propagate, and running apps keep their old
rules until they restart. Test from a new container (`cf run-task` is more reliable than
`cf ssh`), and confirm that a host that isn't allowlisted is refused.

### Restoring public egress for a while

```bash
cf bind-security-group public_networks_egress "$CF_ORG" --space <space> --lifecycle running
```

That lasts until the next deploy to that space. The scheduled static-site jobs don't undo it.

### Turning it off for an environment

Removing a space from `EGRESS_SPACES` makes the plan delete the proxy and the credential
service, so the plan guard stops it. In order:

1. Re-bind public egress (above), then `cf unbind-service` the CMS from
   `digital-gov-egress-cms-<space>` and restart it. CF won't delete a bound service.
2. Remove the space from `EGRESS_SPACES`.
3. Set `TF_ALLOW_DESTROY=true` for that one deploy, then remove it.

## Adding a client

Each client gets its own credentials and ACL. Add it to `local.egress_clients` in
`egress.tf`, with any hosts beyond `egress_base_allowlist`. That creates
`digital-gov-egress-<client>-<space>`, tagged `egress-proxy`. Then:

- **App deployed from `manifest.yml`**: add a placeholder like `# EGRESS_SERVICE_BINDING`
  and a matching block in `cloud-gov-deploy.sh` (binding and network policy).
- **App deployed by Terraform**: add a `cloudfoundry_service_credential_binding` (type
  `app`) next to the credential service in `egress.tf`, plus a `cloudfoundry_network_policy`
  from the app to `module.egress_proxy[0].app_id` on port 61443. Don't use
  `services_external`: it looks services up by name at plan time, so the first apply
  would fail.

The app then reads `proxy_uri` from the service it finds by the `egress-proxy` tag (see
`scripts/bootstrap.sh`) and passes it to each consumer that needs it.

Don't export `http_proxy`/`https_proxy` for the whole container. S3 traffic has to go
direct, because `trusted_local_networks_egress` already allows the S3 gateway ranges and
`aws s3 sync` breaks through the proxy. Guzzle reads `HTTPS_PROXY` in every SAPI, so a
global export would also send the AWS SDK (s3fs) through the proxy. If a single process
needs them, `NO_PROXY` must cover `apps.internal`, the site's own hostnames and the S3
endpoints.

The WAF and `database-backup-bastion` aren't clients: they only reach S3, RDS and Drupal
over `apps.internal`, and nginx `proxy_pass` can't use a CONNECT proxy anyway. The
tf-bastion, which downloads OpenTofu from GitHub when it starts, would be the next one.

## The CMS's consumers

| Consumer | Configured in | Notes |
|---|---|---|
| New Relic PHP daemon | `bootstrap.sh` writes `newrelic.daemon.proxy` into `newrelic.ini` | The daemon ignores `http_proxy` |
| Drupal HTTP client | `$settings['http_client_config']['proxy']` | Its `no` list keeps `localhost`, `apps.internal`, the site's own hostnames (convert_text fetches them) and the bound S3 endpoints off the proxy |

Allowlisted hosts must match the host the app asks for. openid_connect builds its endpoints
from `okta_domain`, which is `auth-preprod.gsa.gov` in `config/sync` and `auth.gsa.gov` in
the production split, so both are listed.

These 403s from the proxy are expected, because the hosts aren't allowlisted:

| Module | Host | Effect |
|---|---|---|
| `update` | `updates.drupal.org` | The Available Updates page shows an error |
| `upgrade_status` | `drupal.org` | No project data (admin only) |

Check the config splits as well as `core.extension.yml` when deciding which modules
are enabled. `config_split.non_local` turns on `s3fs` and `new_relic_rpm` in cloud.gov.

## Rotating credentials

These are the HTTP Basic credentials Caddy checks. Rotate them only if they may have
been compromised.

- **All clients at once**: change `egress_credential_version` in `egress.tf`, then
  restart every client. Until a client restarts, its requests get 407.
- **No downtime**: add a second client with the same allowlist (for example
  `cms_next`), apply, point the app at the new service and restart it, then remove the
  old client and apply.

## Where the state lives

Everything is in the `terraform/infra` state. The first version of this feature had its
own root configuration, with state in the `terraform_remote_state_egress` schema, and was
applied to dev. `terraform/infra/migrate-egress-state.tf` imports those objects. Dev's
proxy credentials rotate once when that runs, and the CMS picks up the new ones from the
same deploy. Once dev has applied it, delete that file and drop the old schema.
