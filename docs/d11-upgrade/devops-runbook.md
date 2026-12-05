# DIGITAL-920 DevOps runbook: shipping Drupal 11.4 from develop to prod

This runbook is for whoever moves the Drupal 11 core bump (#920) from `develop` to prod, and handles the work that has to happen before, during and after it. QA steps are in the [test plan](test-plan.md).

## Strategy: two releases
| Release | Contents | Why |
|---|---|---|
| **A** (D10) | Everything on `develop` today, including the D11 prep (#603): log_stdout 3.0.0, upgrade_status 5.0.0 uninstalled outside Lando, core patch rebase files, and others | Keeps D10-compatible changes apart from the core bump. On prod it uninstalls `upgrade_status` while its code is still installed. |
| **B** (D11) | #920: core 11.4.14, Symfony 7.4, scaffold and config updates | If B has to be rolled back, A's changes stay in place. |

**#920 is a draft and must not merge to `develop` until release A has been cut** (`release/X.Y.0` exists). Otherwise release A would ship D11.

## Facts this runbook relies on
- **Branch → space:**
  - `develop` and `feature/DIGITAL-*-deploydev` → **dev**;
  - `release/*`, `hotfix/*`, `stage` and `*-deploystaging` → **staging**;
  - `main` → **prod**.

  Defined in `.github/workflows/build-and-deploy.yml` and `cloudgov-deploy-app.yml`. Only prod installs with `--no-dev`.
- **Deploy order:**
  1. validate;
  2. OpenTofu infra (`-auto-approve`);
  3. `cf push --strategy rolling`;
  4. post-deploy through `cf ssh`, which runs `orch/deploy_update.sh`: maintenance mode **on**, then `drush deploy` (`updb`, then `cim`, then `cr`, then deploy hooks), then maintenance mode **off**;
  5. static build (`scripts/upkeep`, then `tome:static`, then `aws s3 sync --delete`).
- **A failed post-deploy still shows a green job.** `cloud-gov-post-deploy.sh` ends with `|| echo 'Failed to complete post deploy!'`. Always read the log for `Successfully completed post deploy!`. If `drush deploy` failed, **maintenance mode stays on**.
- **Old schema window:** the rolling push starts serving D11 code against the D10 schema before `updb` runs, for a minute or two. Expect errors in New Relic during that window, and judge the result only after post-deploy has finished.
- **Shared queue:** all deploys share one queue (`concurrency: Build and deploy`, no cancel). A push to `develop` during the prod window waits behind it, and a second waiting run replaces the first.
- **Static builds run hourly:**
  - dev at :15, staging at :30, prod at :45;
  - only for the spaces in `vars.GENERATE_STATIC_SITE_ON_CRON_SPACES`;
  - they can overlap a deploy and sync whatever they render to the live bucket.
- **Backups:**
  - `database-backup.yml` runs **only** at 06:00 UTC, prod only, and can't be started manually;
  - `database-restore.yml` is broken (empty `CF_SPACE`, a missing `awscli-install.sh`, wrong service and object names);
  - uploaded files (`storage` bucket) and the static bucket aren't backed up.
- **Prod SSH:** enabling it needs the **Space Manager** role. Only the pipeline's service account has it. Developers can use `cf run-task` instead.
- **Platform:**
  - prod MySQL is 8.4.9, and D11 needs MySQL 8.0 or later;
  - PHP is `{PHP_83_LATEST}`, and D11 needs 8.3 or later;
  - the WAF blocks `/update.php`, so database updates only run through drush.

Running drush on prod without SSH (replace `CMD`):
```bash
cf target -s prod
cf run-task digital-gov-drupal-prod --name d11-CMD \
  --command 'PATH=/home/vcap/deps/1/bin:/home/vcap/deps/0/bin:/usr/local/bin:/usr/bin:/bin:/home/vcap/app/php/bin:/home/vcap/app/vendor/drush/drush:$PATH && cd /home/vcap/app && drush CMD'
cf logs digital-gov-drupal-prod --recent | grep d11-CMD
```

---

## Phase 0: before release B (one-time prerequisites)
| # | Task | Owner | Done |
|---|---|---|---|
| 0.1 | **Release A is on prod and verified:** post-deploy log OK; `drush pml \| grep upgrade_status` shows it disabled; `config:status` clean; INFO logs in New Relic | DevOps | ☐ |
| 0.2 | **Make a manual prod backup possible.** Add `workflow_dispatch:` to `.github/workflows/database-backup.yml` (separate small PR, through release A or a hotfix). The fallback is a Space Manager running `scripts/pipeline/database-backup.sh` | DevOps | ☐ |
| 0.3 | Check the MySQL version on dev and staging: `drush sqlq "SELECT VERSION()"` returns 8.0 or later | DevOps | ☐ |
| 0.4 | GitHub vars: `INSTALL_DRUPAL_SPACES` must **not** include `staging` or `prod`, because it would run `drush si`. Note the values of `GENERATE_STATIC_SITE_ON_CRON_SPACES`, `MAIN_INSTANCES` and `MAIN_CMS_MEMORY` | DevOps | ☐ |
| 0.5 | Agree a prod window and a content freeze with content owners: about 1 hour, outside 06:00 UTC and outside :45 if possible | PM | ☐ |
| 0.6 | Decide on the restore path (§Rollback) and do a dry run on dev | DevOps | ☐ |

## Phase 1: dev, before review
1. Create `feature/DIGITAL-920-d11-core-bump-deploydev` from the #920 head and push it. This deploys to **dev**.
2. Watch the run: `gh run watch <id>`. In the **Update App** log:
   - [ ] the `updb` list shows the core 11.x updates, then `[success] Finished performing updates.`
   - [ ] `cim`: `There are no changes to import` (or only the split-related ones)
   - [ ] `Successfully completed post deploy!`
   - [ ] the static build step succeeded
3. Run the test plan §3, §4, §5.2 and §7 on dev, and record the results in the sign-off table.
4. Dev now runs D11 until the next push to `develop`, which redeploys develop (D10). That's expected. **Pushing develop to D10 over a D11 database is not supported**, so if dev has to go back to D10, restore dev's DB (see §Rollback).

## Phase 2: merge to develop (after release A is cut)
1. Don't rebase. Merge `origin/develop` into #920, regenerating the lock as in `docs/d11-upgrade-prep/`, then take #920 out of draft and get review.
2. Merge to `develop`. Dev redeploys with D11; repeat the Phase 1 checks.
3. From this point `develop` is D11. A D10 hotfix must be cut from `main` (`hotfix/X.Y.Z`).

## Phase 3: staging (release B)
1. **Refresh staging's DB from prod** so the upgrade path runs on real data. Because the restore workflow is broken, do it by hand:
   ```bash
   # Latest prod backup (Space Developer can read the backup bucket via service key).
   scripts/download_backup.sh -c digital-gov-backup-prod -s prod -d latest   # newer objects live under YYYY/MM/DD/
   # Import into staging through the staging DB bastion tunnel:
   cf target -s staging
   # <bastion-app> = digital-gov-${DATABASE_BACKUP_BASTION_NAME}-<space> (GitHub var); see scripts/pipeline/database-backup.sh
   cf connect-to-service --no-client <bastion-app> digital-gov-mysql-staging > tunnel.txt &
   mysql -h 127.0.0.1 -P <port> -u <user> -p<pass> <dbname> < latest.sql
   ```
   Before the import, stage must still be on release A code. If it's already on B, push release A again to staging first, or re-run its workflow.
2. Run `./robo.sh create-release release X.Y.0` from `develop`. It pushes `release/X.Y.0` and tag `vX.Y.0`, which deploy to **staging**.
3. Check the Update App log as in Phase 1, step 2.
4. Run the whole test plan on staging (§3–§7). QA signs off, and the product owner approves the release.
5. Fixes go in PRs against `release/X.Y.0`, then `./robo.sh drupal-project:re-tag-release`.

## Phase 4: prod
**T-1 day**
- [ ] Remind content owners about the freeze.
- [ ] Confirm that the 06:00 UTC backup succeeded (GitHub Actions → Database Backup).
- [ ] Open the release PR `release/X.Y.0` → `main`, approved but **not merged**.

**T-0 (window start)**
1. [ ] **Freeze content:** announce it in the team channel.
2. [ ] **Pause scheduled static builds:** remove `prod` from `GENERATE_STATIC_SITE_ON_CRON_SPACES`, and note the old value.
3. [ ] **Fresh backup:** run **Database Backup** (workflow_dispatch from 0.2) and wait for the green run. Note the S3 object (`YYYY/MM/DD/<ts>.sql.gz`).
4. [ ] **Record the current code:** `cf revisions digital-gov-drupal-prod` (note the current revision number) and `git rev-parse origin/main`.
5. [ ] Make sure nothing else is in the deploy queue: `gh run list --workflow build-and-deploy.yml --status in_progress`.

**Deploy**
6. [ ] Merge the release PR into `main` with **"Create a merge commit"**.
7. [ ] Watch the run, and read the Update App log for everything listed in Phase 1, step 2.
8. [ ] If the log says `Failed to complete post deploy!`, go to **§Failure during deploy**.

**Verify (about 15 minutes)**
9. [ ] Maintenance mode is off: the front end loads for anonymous users. If not, run `drush state:get system.maintenance_mode` through `cf run-task`.
10. [ ] Run the test plan's prod smoke subset: §3.1, §4.1 (SSO), §4.2, §4.3 with one draft node (delete it afterwards), and §7.3–§7.6.
11. [ ] New Relic: the error rate is back at baseline 10 minutes after post-deploy.

**After**
12. [ ] Restore `GENERATE_STATIC_SITE_ON_CRON_SPACES` to the old value. Confirm the next :45 static build, or the deploy's own upkeep task, finished.
13. [ ] Lift the content freeze.
14. [ ] **Back-merge** `main` → `develop` through a PR from a `task/merge-main-X.Y.0-back` branch.
15. [ ] Follow-up ticket: move `drupal/upgrade_status` to `require-dev`, which is now safe because release A uninstalled it on prod.

## Rollback

### Failure during deploy (post-deploy failed, maintenance mode on)
1. Read the error in the Update App log.
2. If `updb` **didn't start**, the D10 database is intact. Roll back the code:
   ```bash
   cf rollback digital-gov-drupal-prod --version <revision from step 4>
   ```
   Then turn maintenance mode off:
   ```bash
   drush state:set system.maintenance_mode 0 -y && drush cr
   ```
   Run it through `cf run-task`. Then revert the merge on `main` in a PR, so the next deploy doesn't redeploy D11.
3. If `updb` **partly ran**, do a full rollback (next section).

### Full rollback (D11 is live but broken, or `updb` partly ran)
D10 code doesn't run against a database that D11's updates have changed. Rolling back means going back to the pre-deploy backup, and **content edits made after the backup are lost**. That's why there's a content freeze.
1. Turn maintenance mode on through `cf run-task`.
2. Roll the code back: `cf rollback digital-gov-drupal-prod --version <revision from step 4>`.
3. Restore the database from the step 3 backup with the manual tunnel (Phase 3, step 1, targeting `prod` and `digital-gov-mysql-prod`). This needs Space Manager or the pipeline account.
4. Run `drush cr`, then `drush cim -y`. Check that `config:status` is clean, then turn maintenance mode off.
5. Rebuild the static site: run **Generate Static Site (prod)**, or wait for :45 after restoring the variable.
6. Revert the release merge on `main` in a PR, then back-merge to `develop`.

### Dev or staging
These follow the same pattern, without the freeze. Use that space's latest backup, or refresh it from prod.

## Known pipeline gaps (suggested follow-up tickets)
1. Make `cloud-gov-post-deploy.sh` exit non-zero when `drush deploy` fails, so a failed post-deploy fails the job.
2. Add `workflow_dispatch` to `database-backup.yml`. Fix `database-restore.yml`:
   - the `BRANCH`/`CF_SPACE` evaluation;
   - the `awscli-install.sh` call, which should be `deb-awscli.sh`;
   - service names that use the space, not the branch;
   - the `latest.sql.gz` object name.
3. Back up the `storage` S3 bucket.
4. Put scheduled static builds in the deploy workflow's concurrency group.
5. Fix `docs/releases.md`: it mentions a "prod branch" (it's `main`) and says tags deploy (they don't).
6. Turn on maintenance mode **before** `cf push`, to close the old-schema window.
