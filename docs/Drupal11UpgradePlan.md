# Drupal 11 upgrade plan

Living plan for upgrading digital-gov-drupal from Drupal **10.6.23** to **11.4.x**. Each item
lands on Drupal 10 as its own ticket and PR, except the final core bump. When an item merges,
strike it through and mark it **Done** (ticket, PR) in the same change.

Background, method and pitfalls: [`d11-upgrade-prep/`](d11-upgrade-prep/README.md).

## Target
- **Drupal 11.4.14**, the newest 11.4 release as of 2026-12-01 (DIGITAL-920). The prep was
  scanned against 11.4.12. Re-check for a newer 11.4 security release right before release B.
- 11.5 is ruled out: `drupal/s3fs` 3.12.0 (latest) allows only
  `>=11.4.3 <11.5` within 11.x.

## Status (2026-11-17, branch `feature/DIGITAL-911-d11-upgrade-prep`)

### Contrib blockers
Semver check of every locked package with a `drupal/core` requirement (75 packages) against
11.4.12, confirmed by `composer prohibits drupal/core 11.4.12`:

| Package | Locked | Fix | Lands on D10? |
| --- | --- | --- | --- |
| `drupal/log_stdout` | 1.5.0 (`^8.8 \|\| ^9 \|\| ^10`) | 3.0.0 (`^8.8 \|\| ^9 \|\| ^10 \|\| ^11`) | Yes |
| `drupal/core-recommended` | 10.6.20 | 11.4.x | No (the bump) |

Every other package already allows 11.4.12.

### upgrade_status 5.0.0 scan
Command: `lando drush us-a --all --format=csv`. It covered 84 projects, and 79 were "Nothing to do".

| Project | Category | Finding |
| --- | --- | --- |
| `log_stdout` | Update | 3.0.0 is D11-ready (item 3) |
| `ec_shortcodes`, `ec_uswds` | Update requirements | `core_version_requirement: ^9 \|\| ^10` (item 2) |
| `digital_gov` theme | Update requirements | `core_version_requirement: ^10` (item 2) |
| `digital_gov` theme | After Drupal 11 | Twig `spaceless` ×5: `node--short-post--teaser` :76, :80; `node--news--teaser` :69; `paragraph--internal-content--featured-links` :45, :52 (deferred, see "Drupal 12 prep") |
| `ec_uswds` | After Drupal 11 | `ec_uswds.module:37`: `template_preprocess_ec_usasummarybox()` needs `'initial preprocess'` (deprecated 11.3, removed 12.0) (deferred) |
| `dg_autologout` | After Drupal 11 | `js/autologout.js:164`: `dialogClass` dialog option (deprecated 10.3, ignored in 12.0) (deferred) |
| `digital_gov_migration` | Remove | Custom module that isn't installed (open question) |

The only other "Update requirements" hit is a test module inside `config_split`, which is never installed.

### Manual checks (upgrade_status doesn't report these)
| Check | Result |
| --- | --- |
| `ConfigFormBase` passes `$typedConfigManager` | OK. `AutologoutSettingsForm` passes `config.typed` to the parent. |
| `private` properties on serializable classes | **1:** `AutologoutSettingsForm::$maxAllowedTimeout` (line 34) (item 4) |
| `attach_library()` without an extension prefix | None |
| `core_version_requirement` without `^11` | `ec_shortcodes`, `ec_uswds`, `digital_gov` (item 2) |

### Patches
| Patch | On 11.4 | Action |
| --- | --- | --- |
| `drupal/core` #2916377 (`2916377-53.patch`) | 1 of 2 hunks fails (context drift) | Rebased as `patches/core-2916377-css-identifiers_d11.patch`, unreferenced (item 5, done) |
| `core-composer-scaffold` implicit-drupal-core-disable | Applies | Re-check at the bump |
| Contrib patches | Not tested | Packages don't change for D11; re-check during the bump |

`composer-exit-on-patch-failure` is not set, so at the bump, read the `composer update` output for every "Could not apply patch" line.

Orphaned patch files: `deafult_content_2698425.patch`, `default_content-3200212-25.patch` and
`default_content-hook-exclude-content.patch` were deleted in item 6.

## Items

1. ~~**upgrade_status 5.0.0, enabled only in the `local` split; full scan; this plan.**~~
   **Done** (DIGITAL-911, #574, merged via #603). 4.3.10 fataled mid-scan. 5.0.0 stable has been released
   since the prep docs were written, so it's pinned instead of 5.0.0-alpha3. Its post-update
   deletes `upgrade_status.settings`, so that file is removed from `config/sync`.
   The package stays in `require`, not `require-dev`. Prod (`main`) is the only space that
   installs with `--no-dev`. If the package were dev-only, its code would be gone before
   `drush deploy` ran, the config import couldn't uninstall the module, and it would stay in
   prod's `core.extension` as a missing module. The move to `require-dev` is a follow-up
   after release A, the first release containing #603, has deployed to prod. It isn't part
   of DIGITAL-920.
2. ~~**`core_version_requirement: ^10 || ^11`** for `ec_shortcodes`, `ec_uswds` and the
   `digital_gov` theme.~~ **Done** (DIGITAL-914, #579, merged via #603). A rescan shows no "Update
   requirements" for these three projects.
3. ~~**log_stdout 3.0.0** with `severity_level: 7` in `config/sync/log_stdout.settings.yml`.
   Verify all 8 levels (recipes §5).~~ **Done** (DIGITAL-915, #580, merged via #603). All 8 levels log
   (5 to stderr, 3 to stdout), identical to 1.5.0 apart from the date. Negative control:
   without `severity_level`, only EMERGENCY logs.
4. ~~**`AutologoutSettingsForm::$maxAllowedTimeout`**: change it from `private` to `protected`,
   then run a serialize round-trip.~~ **Done** (DIGITAL-916, #581, merged via #603). As `private`, the
   property was left out of the serialized form and came back only through the class
   default. As `protected`, it's serialized, and the injected services are still restored.
   `max_timeout` validation still rejects values above 2147483.
5. ~~**Rebase the #2916377 core patch** against 11.4.12 as an unreferenced `_d11` file. Check
   for a newer upstream reroll first.~~ **Done** (DIGITAL-917, #582, merged via #603). The result is
   `patches/core-2916377-css-identifiers_d11.patch`. It applies to 11.4.12 with no fuzz or
   offset, and fails on 10.6.20 as expected. Upstream's 2025-06-20 "11.2 patch" was rejected:
   it also allows `; < = > ?` and drops 11.4's `(string)` cast. On 28 sample identifiers,
   `cleanCssIdentifier()` gives the same output on patched 11.4.12 as on today's patched
   10.6.20. Without the patch, 11 of them differ.
6. ~~**Delete the 3 orphaned `default_content` patch files.**~~ **Done** (DIGITAL-918, #583, merged via #603).
   No patch list or script references them:
   - `deafult_content_2698425.patch` was replaced by a reroll in DIGITAL-47 (2024-12-30);
   - the other two were dropped from `composer.patches.json` in DIGITAL-715 (2026-02-18).

   The Twig `spaceless` cleanup originally planned for this ticket is deferred; see "Drupal 12 prep".
7. *Deferred (DIGITAL-919):* see "Drupal 12 prep".
8. **Core bump to 11.4.14** (DIGITAL-920). **In progress**, draft PR. It ships as **release B**,
   after release A (the D10 prep). Test plan: [`d11-upgrade/test-plan.md`](d11-upgrade/test-plan.md).
   DevOps runbook: [`d11-upgrade/devops-runbook.md`](d11-upgrade/devops-runbook.md).
   - Composer:
     - core 11.4.14;
     - `core-dev ^11` (PHPUnit 11, PHPStan 2);
     - Robo pin removed (5.2.4);
     - `chi-teck/drupal-code-generator` 4.2 on Console 7.4;
     - `symfony/runtime` plugin allowed;
     - the D11 #2916377 patch;
     - all 14 patches apply.
   - Scaffold: compared by hand, because core scaffolding is disabled.
     - New `index.php` and committed `web/autoload_runtime.php`.
     - 11.4 `.htaccess`.
     - `web.config` removed.
   - Settings: `state_cache` removed.
   - Upgrade path on a prod copy: 10 `hook_update_N` and 27 post-updates.
     - The 29 config files the post-updates change are exported, so `cim` after `updb` is a no-op.
   - Found by testing on 11.4:
     - The dead `digital_gov/php-includes/preprocess.inc` caused a 500 on every page, because
       11.4's hook collector registers functions from files nothing includes. Removed.
     - `media--video.html.twig` printed `{{ elements }}`. On 11.4, recursive-render protection
       aborts that, so embedded YouTube videos vanished (29 static pages). It now prints
       `{{ content }}`.
   - PHPStan 2: 4 findings fixed, 6 baselined (see "Drupal 12 prep").
   - `drupal/upgrade_status` stays in `require` (see item 1).

## Drupal 12 prep (deferred, not needed for 11.x)
These items still work on Drupal 11 and only raise deprecation notices, so they're deferred
until after the core bump:
- **Twig `spaceless`** (5 uses, listed above). Removed in Twig 4. Verify byte-identical output
  when replacing it.
- **`'initial preprocess'`** for `ec_usasummarybox` (DIGITAL-919). Removed in Drupal 12.0.
  Check that the key is safe on the core version in use.
- **`dialogClass`** in `dg_autologout/js/autologout.js` (DIGITAL-919). Ignored from Drupal
  12.0; use the `ui-dialog` key of `classes` instead.
- **PHPStan baseline** (`phpstan-baseline.neon`, from DIGITAL-920):
  - `check_markup()` ×4 in `ConvertTextForm`. Return `processed_text` render arrays instead.
  - `user_cookie_save()` in `dg_autologout.module`. It has no replacement, so set the cookie directly.
  - `AutologoutRoles` extends `DrupalSqlBase`. `migrate_drupal` is removed in 12; delete it if the
    D7 migration is finished.
- **upgrade_status on D11** scans for D12 readiness. Every custom project is flagged, mostly for
  `core_version_requirement` without `^12`.

## Open questions
- ~~Is the cloud.gov database at or above D11's minimum version?~~ Prod runs MySQL 8.4.9 (from the
  backup dump headers); D11 needs 8.0 or later. Dev and staging are checked in runbook Phase 0.
- Can the uninstalled custom module `digital_gov_migration` be deleted?
- ~~Which test suites cover the site end to end?~~ There are none apart from `robo validate:all`.
  The manual and diff-based checks are in [`d11-upgrade/test-plan.md`](d11-upgrade/test-plan.md).
- Is the #2916377 patch still needed? Does the site still emit CSS identifiers containing
  `. / : @`?
