# DIGITAL-920 test plan: Drupal 10.6.23 → 11.4.14

This plan is for QA and developers verifying the core bump. Run it on each environment in turn: local, then dev, then staging, then prod. The [DevOps runbook](devops-runbook.md) says when each part runs.

## What changed
- **Core:** `drupal/core-recommended`, `core-composer-scaffold` and `core-project-message` move to 11.4.14.
- **Dev tooling:** `drupal/core-dev ^11`, so PHPUnit 11 and PHPStan 2.
- **Dependencies:** Symfony 7.4 and Robo 5.2. The `~5.1.0` Robo pin is removed.
- **Core patch:** #2916377 now uses the D11 rebase, `patches/core-2916377-css-identifiers_d11.patch`.
- **Scaffold files:** updated by hand, because scaffolding is disabled for core.
  - The new `index.php` uses the Symfony Runtime through `web/autoload_runtime.php`.
  - `.htaccess` gains brotli and webp rules.
  - `web.config` is removed.
- **Settings:** `state_cache` is removed. The lando DB driver namespace is updated.
- **Config:** 29 exported files from core's post-updates (`config/sync`).
- **Custom code:**
  - The dead `digital_gov/php-includes/preprocess.inc` is removed. On 11.4 it caused a 500 on every page.
  - `media--video.html.twig` prints `{{ content }}` instead of `{{ elements }}`. On 11.4, recursive-render protection aborted it, and embedded YouTube videos disappeared.
  - Four fixes for PHPStan 2 findings, and six deprecations baselined in `phpstan-baseline.neon` for D12 prep.

## Pass criteria
A step passes only if it meets all of these:
- No PHP errors or new `warning`/`error` lines in the logs.
- `drush config:status` reports "No differences".
- The status report has no new errors.

The **Local result** column below records what was verified on 2026-12-01 against a copy of the prod DB from 2026-11-03.

## 1. Automated checks (local + CI)
| # | Check | Command | Expect | Local result |
|---|---|---|---|---|
| 1.1 | Code standards, lock, PHPStan, Twig | `./robo.sh validate:all` | All valid | ✅ |
| 1.2 | Composer metadata | `lando composer validate --no-check-publish` | Valid (warnings OK) | ✅ |
| 1.3 | Every patch applies | `lando composer install` from an empty `vendor/` | 14 patches applied, no "Could not apply" | ✅ |
| 1.4 | Prod build keeps upgrade_status | `lando composer install --no-dev --dry-run` | `drupal/upgrade_status` not removed | ✅ |
| 1.5 | D12 readiness baseline | `lando drush us-a --all` | Informational only: on D11 upgrade_status scans for D12. Every custom project is "Incompatible" with D12, mostly because `core_version_requirement` lacks `^12` | ✅ recorded |

## 2. Upgrade path on a prod DB copy
This is the sequence prod will run: `drush deploy` does `updb`, then `cim`, then `cr`, then deploy hooks.

1. On `develop`, run `composer install`, then import a fresh prod dump.
   - Locally, Lando's MariaDB 10.6 needs `sed 's/utf8mb4_0900_ai_ci/utf8mb4_general_ci/g'` on the dump first.
2. Run `drush deploy`. This is the **release A** state, and `config:status` must be clean.
3. Check out this branch, run `composer install`, then `drush deploy`.

| # | Expect | Local result |
|---|---|---|
| 2.1 | `updb` runs 10 `hook_update_N` (`system` 11001–11401, `views` 11201) and about 27 post-updates, all from core, with no errors | ✅ 37 completed |
| 2.2 | `cim` after `updb` reports **"There are no changes to import"**, because the exported config already matches | ✅ |
| 2.3 | `config:status` clean, `updb` "No pending updates" | ✅ |
| 2.4 | `drush status` reports Drupal 11.4.14 and the bootstrap succeeds | ✅ |

## 3. Anonymous pages
| # | Check | Expect | Local result |
|---|---|---|---|
| 3.1 | `/`, `/guides`, `/resources`, `/news`, `/events`, `/about`, `/sitemap.xml`, `/rss.xml` | 200, rendered with the theme | ✅ |
| 3.2 | Seeded sample of 61 URLs: every content type, taxonomy, redirects, 404s | Same status code as on `develop` for every URL | ✅ 61/61 |
| 3.3 | Unknown path | Themed 404 | ✅ |
| 3.4 | Header and footer | Logo, site name, menus, identifier (the logo URL now comes from `ThemeSettingsProvider`) | ✅ |

## 4. Editorial and admin checks (log in as admin, then as editor)
| # | Check | Expect | Local result |
|---|---|---|---|
| 4.1 | Login: one-time link locally; OpenID Connect (GSA SSO) on cloud.gov | Logged in | ✅ locally. **SSO on dev/stage** |
| 4.2 | `/admin/content`, `/admin/people`, `/admin/structure/types`, `/admin/reports/status` | 200 | ✅ |
| 4.3 | Create, edit and publish one node of each content type. Use CKEditor 5 lists, links, embedded content shortcodes and the media library | Saves, renders correctly, no JS console errors | dev/stage |
| 4.4 | Media: upload an image and a file (s3fs on cloud.gov) | Stored and displayed | dev/stage |
| 4.5 | Content moderation: draft → review → published, and a VBO bulk workflow transition | State changes and notifications | dev/stage |
| 4.6 | Scheduler: schedule publish and unpublish 2 minutes out, then run cron | Acts on the next cron | dev/stage |
| 4.7 | Sitewide alert: create, view, delete | Shows on the front end, and in the static build | dev/stage |
| 4.8 | Autologout: settings save; the timer AJAX call (`/dg_autologout_ajax_get_time_left`) returns 200; idle logout works | `activity` is read from the POSTed `uactive` | ✅ endpoint. **Idle logout on dev** |
| 4.9 | Redirects and path aliases: create a redirect, change an alias | Both resolve | dev/stage |
| 4.10 | `xmlsitemap:regenerate`, then `drush cron` | No errors | dev/stage |

## 5. Logging (log_stdout 3.0.0)
| # | Check | Expect | Local result |
|---|---|---|---|
| 5.1 | Log one message at each of the 8 levels (recipe in `docs/d11-upgrade-prep/verification-recipes.md` §5) | 5 lines to stderr (EMERGENCY..WARNING), 3 to stdout | ✅ 5 / 3 |
| 5.2 | Cloud.gov | INFO and NOTICE lines appear in `cf logs` and New Relic | dev/stage |

## 6. Rendering and static-site comparison against `develop`
Use recipes §3 and §4 in `docs/d11-upgrade-prep/verification-recipes.md`, with the same DB state on both sides.
- **6.1 Page diff.** Fetch the seeded 61-URL sample on `develop` and on this branch. Normalize the volatile parts (aggregate CSS/JS hashes, `ajaxPageState`, form tokens, timestamps), then diff.
  - Expected differences: core markup and library changes in Drupal 11.
  - Anything content-related, such as missing blocks, fields or links, is a failure.
- **6.2 Tome static build.** Run `drush tome:static` on both branches, then `diff -r` the output.
  - Exclude `core/assets/vendor` and the aggregate file names.
  - Same expectations as 6.1.
- **6.3 Local result** (2026-12-01, same release A data on both sides):
  - **Live pages:** all 61 sampled URLs and 5 admin URLs return the same status codes.
    - Visible text and links match on 58 pages.
    - On 3 pages one list item changed position. `featured_resources` and the topic lists sort only by `field_page_weight`, and the two items have equal weights. This is pre-existing; follow-up: add a tiebreaker sort.
  - **Tome:** develop produced 4,676 files and D11 4,660. The 17 files only on develop are core assets that D11 removed (system CSS components, message icons, `oembed.formatter.css`).
    - Of 4,571 HTML pages, 4,567 have identical text and links, and 3 differ only in order (the weight ties above).
    - The first D11 build lost the **YouTube embeds on 29 pages**. Fixed in `media--video.html.twig`, then re-verified.
    - `guides/plain-language/index.html` varies between builds because **two nodes share the alias `/guides/plain-language`** (node 4362, the guide, and node 3907, a resource). Pre-existing content issue; fix the alias in content.
  - **D11 improvement:** develop shows PHP 8.3 "dynamic property `$originalEntity`" deprecations from memcache-cached entities. D11 has none.

## 7. Platform checks per cloud.gov space
| # | Check | Expect |
|---|---|---|
| 7.1 | `drush sqlq "SELECT VERSION()"` | MySQL 8.0 or later (prod is 8.4.9) |
| 7.2 | `php -v` and `php -m` in the app (`cf ssh` or a task) | PHP 8.3 or later; `gd`, `pdo_mysql`, `redis`, `apcu` present |
| 7.3 | `/admin/reports/status` | No errors apart from known environment ones |
| 7.4 | `/admin/reports/redis` | Connected, hits increasing |
| 7.5 | Post-deploy log | Contains "Successfully completed post deploy!", **not** "Failed to complete post deploy!" |
| 7.6 | Static site after upkeep | Loads; spot-check 5 pages and the sitewide alert |

## 8. Sign-off
| Environment | Tester | Date | Result | Notes |
|---|---|---|---|---|
| Local | Claude Code (for arpage) | 2026-12-01 | Pass (§1, §2, §3, §4.1, §4.2, §4.8 endpoint, §5.1, §6) | Prod copy from 2026-11-03 |
| Dev (`-deploydev`) | | | | |
| Staging (release B) | | | | |
| Prod | | | | |
