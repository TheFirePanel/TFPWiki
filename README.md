# TFPWiki

Docker image for **TFPWiki**, the wiki for The Fire Panel. It is built on the official `mediawiki` FPM image (currently MediaWiki 1.47) and runs nginx, PHP-FPM, cron and a MediaWiki job runner inside a single container under supervisord.

GitHub Actions builds the image on every push and pull request, tests it, and if that passes pushes it to `ghcr.io/thefirepanel/tfpwiki` (see [.github/workflows/build-docker.yaml](.github/workflows/build-docker.yaml)). Images are tagged by branch (`main` is published as `:main`) and by commit (`:sha-xxxxxxx`).

## Repository layout

| Path | Purpose |
| --- | --- |
| [Dockerfile](Dockerfile) | Image definition: system packages, LuaSandbox, Composer, extension install, config copy. |
| [LocalSettings.php](LocalSettings.php) | Wiki-specific MediaWiki settings. Baked into the image. |
| [config/](config/) | Files copied into the image root as-is (`config/etc/...` becomes `/etc/...`, and so on). |
| [config/var/www/html/CommonSettings.php](config/var/www/html/CommonSettings.php) | Baked-in settings for site name, server URL, secret key, database and web server paths. |
| [scripts/entrypoint.sh](scripts/entrypoint.sh) | Container entrypoint. |
| [scripts/extensionInstaller.sh](scripts/extensionInstaller.sh) | Clones extra extensions and runs Composer at build time. |
| [scripts/generateSitemap.sh](scripts/generateSitemap.sh) | Generates the sitemap; run at startup and daily by cron. |
| [scripts/jobRunner.sh](scripts/jobRunner.sh) | Long-running MediaWiki job queue worker. |
| [scripts/updateDatabase.sh](scripts/updateDatabase.sh) | Runs MediaWiki's database updater once per new container. |
| [tests/smoke.sh](tests/smoke.sh) | Smoke test that CI runs against every image before publishing it. |
| [docker-compose.example.yaml](docker-compose.example.yaml) | Example deployment with MariaDB. |

## How settings are loaded

Settings are split between two files:

- **`CommonSettings.php`** is copied into the image at `/var/www/html/CommonSettings.php`. It holds the values that are the same for any deployment of this image and that come from environment variables (site name, server, secret key, database connection, URL paths, job runner and proxy settings).
- **`LocalSettings.php`** lives in the root of this repository and holds everything specific to TFPWiki: logos, skins, enabled extensions, permissions, uploads, SMTP, S3, OpenID Connect and Discord. It starts by including `CommonSettings.php`.

Both files are baked into the image, so settings and extensions always ship together. Settings changes go live when the new image is deployed: merge to `main`, wait for CI to build it, then pull it and recreate the container. Restarting the old container isn't enough.

### Startup sequence

When the container starts, the entrypoint:

1. Writes the container environment to `/etc/environment` so cron jobs can see it.
2. Runs MediaWiki's database updater, once per new container (see [Deploying and rolling back](#deploying-and-rolling-back)).
3. Unless `DEBUG` is on, generates the sitemap and appends `Sitemap: $MW_SERVER/sitemap.xml` to `robots.txt`.
4. Starts supervisord, which runs nginx, PHP-FPM, cron and the job runner.

### Debug mode

When `DEBUG` is `true`, `1`, `yes` or `on`, the entrypoint skips the sitemap generation. Any other value, or leaving it unset, means production.

## Environment variables

### Core (required)

Read by `CommonSettings.php` and the entrypoint.

| Variable | Description |
| --- | --- |
| `DEBUG` | Optional. `true` enables debug mode (see above). Unset or `false` means production. |
| `MW_SITENAME` | Wiki name (`$wgSitename`). Also used to derive `$wgMetaNamespace`, with spaces replaced by underscores. |
| `MW_SERVER` | Full base URL including protocol, e.g. `https://wiki.thefirepanel.com` (`$wgServer`). Also used for the sitemap. |
| `MW_SECRET` | Secret key (`$wgSecretKey`). Use a long random string. |
| `DB_HOST` | MySQL/MariaDB host. |
| `DB_NAME` | Database name. |
| `DB_USER` | Database user. |
| `DB_PASS` | Database password. |
| `DB_AUTO_UPDATE` | Optional. `false` skips the database updater on start. Use it when pointing a test image at the production database. |

### Optional features

These are read by `LocalSettings.php`. Each feature is only enabled when its "trigger" variable is set; the other variables in the group are then expected to be set too.

**SMTP email** (trigger: `SMTP_HOST`)

| Variable | Description |
| --- | --- |
| `SMTP_HOST` | SMTP server host. |
| `SMTP_PORT` | SMTP server port. |
| `SMTP_DOMAIN` | Domain used in the HELO/EHLO greeting. |
| `SMTP_USERNAME` | SMTP username. |
| `SMTP_PASSWORD` | SMTP password. |
| `SMTP_SENDER` | Address used for `$wgPasswordSender` and `$wgEmergencyContact`. |

Enables wiki email and user-to-user email. Email authentication and talk page/watchlist notifications are turned off.

**S3 file storage** (trigger: `S3_KEY`)

| Variable | Description |
| --- | --- |
| `S3_KEY` | Access key ID. |
| `S3_SECRET` | Secret access key. |
| `S3_NAME` | Bucket name. |
| `S3_REGION` | Bucket region. |
| `S3_PREFIX` | Top-level subdirectory within the bucket. |
| `S3_DOMAIN` | Public domain used to serve files from the bucket. |

Loads the `mediawiki-aws-s3` extension so uploads are stored in S3 instead of the container filesystem.

**OpenID Connect login** (trigger: `ID_SECRET`)

| Variable | Description |
| --- | --- |
| `ID_PROVIDER` | OpenID provider URL. |
| `ID_CLIENT` | Client ID. |
| `ID_SECRET` | Client secret. |

Loads `PluggableAuth` and `OpenIDConnect`. Local account creation is disabled, accounts are auto-created on first login, and usernames come from the `preferred_username` claim (the Discourse username). Existing users are re-linked by username via `$wgOpenIDConnect_MigrateUsersByUserName`.

**Discord notifications** (trigger: `DISCORD_WEBHOOK`)

| Variable | Description |
| --- | --- |
| `DISCORD_WEBHOOK` | Discord webhook URL that receives wiki activity. |

Loads the `mw-discord` extension.

## Extensions

### Bundled with MediaWiki

Most extensions and skins enabled in `LocalSettings.php` (AbuseFilter, Cite, Echo, Scribunto, VisualEditor and so on) ship with the MediaWiki base image and only need a `wfLoadExtension()` / `wfLoadSkin()` line. Scribunto uses the LuaSandbox engine, which is compiled via PECL in the Dockerfile.

### Extra extensions

Extensions not bundled with MediaWiki are installed at **image build time** by [scripts/extensionInstaller.sh](scripts/extensionInstaller.sh):

- [mw-discord](https://www.mediawiki.org/wiki/Extension:Discord)
- [mediawiki-aws-s3](https://www.mediawiki.org/wiki/Extension:AWS)
- [Disambiguator](https://www.mediawiki.org/wiki/Extension:Disambiguator)
- [MobileFrontend](https://www.mediawiki.org/wiki/Extension:MobileFrontend)
- [OpenID_Connect](https://www.mediawiki.org/wiki/Extension:OpenID_Connect)
- [PluggableAuth](https://www.mediawiki.org/wiki/Extension:PluggableAuth)

The installer:

1. Shallow-fetches each repository into `/var/www/html/extensions/`, retrying up to three times on network failure.
2. Runs `composer update --no-dev` in `/var/www/html`. [composer.local.json](config/var/www/html/composer.local.json) uses the merge plugin to pull in every extension's and skin's `composer.json`, so extension PHP dependencies are installed automatically.

The installer is deleted from the image after it runs.

### Adding an extension

1. Add an entry to the `repos` array in [scripts/extensionInstaller.sh](scripts/extensionInstaller.sh):

   ```bash
   ["<git url>"]="<ref> [directory name]"
   ```

   - Use `$MW_BRANCH` if the extension has `REL1_xx` branches, otherwise pin a tag or full commit hash.
   - The directory name is optional and defaults to the last part of the repository URL. It must match the name passed to `wfLoadExtension()`. For Wikimedia repositories (`mediawiki-extensions-Foo`) you will normally need to set it to `Foo`.
   - If an extension's `composer.json` breaks the Composer step, add the extension's directory name to `IGNORE_COMPOSER`.

2. Add `wfLoadExtension('<directory name>');` and any configuration to `LocalSettings.php`.
3. Merge, then deploy the new image. It contains both the extension and the settings that load it.

`$MW_BRANCH` follows the MediaWiki version in the `Dockerfile`, so a major bump moves those extensions automatically. If one doesn't have a branch for the new version yet, the build fails instead of shipping a mismatch. `mediawiki-aws-s3` is pinned to a release tag, so check it for a new release when bumping MediaWiki.

## Background tasks

| Task | Where | Schedule |
| --- | --- | --- |
| Job queue | [scripts/jobRunner.sh](scripts/jobRunner.sh) under supervisord | Continuous. `$wgJobRunRate` is `0`, so jobs are never run during web requests. |
| Sitemap | [scripts/generateSitemap.sh](scripts/generateSitemap.sh) via [cron](config/etc/cron.d/cron) | At startup (production only) and daily at 00:00 UTC. Served at `/sitemap.xml`. |

## Testing

CI runs [tests/smoke.sh](tests/smoke.sh) against every image before publishing it. It starts the image with an empty database and a stand-in for Discord, waits for the health check, then logs in, edits a page and uploads a file. If any of that fails, the image isn't published and the container logs are in the CI output.

It uses a local account and stores uploads locally, so it doesn't cover OpenID Connect or S3. To run it yourself (needs Docker, `curl` and `jq`):

```bash
docker build -t tfpwiki:dev .
bash tests/smoke.sh tfpwiki:dev
```

## Deploying and rolling back

Every pushed commit gets its own image tag, `:sha-` plus the first 7 characters of the commit. Use one of those in your compose file to control exactly what runs:

```yaml
image: ghcr.io/thefirepanel/tfpwiki:sha-xxxxxxx
```

To roll back, put the previous tag back and recreate the container. **Back up the database before deploying a MediaWiki upgrade.** The new container updates the schema as soon as it starts, and going back to an older MediaWiki version after that isn't supported.

If the updater fails, the wiki still starts. Look for `Database updates FAILED` in the logs, fix the cause, then restart the container to try again.

nginx, PHP-FPM and the job runner restart if they crash. The container's health check loads the wiki's API, so `docker ps` shows it as `unhealthy` if nginx, PHP or the database is down. Docker only reports this, it doesn't restart the container.

## Logs

MediaWiki exceptions, PHP errors and file/S3 errors go to the container logs:

```bash
docker logs -f mediawiki
```

## Running locally

1. Copy [docker-compose.example.yaml](docker-compose.example.yaml) to `docker-compose.yaml` and change the placeholder passwords and secret.
2. To test local `LocalSettings.php` changes, uncomment the `volumes` entry so your copy is used instead of the one in the image.
3. Start it with `docker compose up -d`. The wiki is available on port `8080`.

An empty database won't have any MediaWiki tables, so the easiest route is loading a dump from production into the `database` container. The container updates the schema to match its MediaWiki version and extensions when it's first created. To run the updater by hand:

```bash
docker exec -it mediawiki php maintenance/run.php update --quick
```

The image trusts `X-Forwarded-For` from private network ranges (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), so it is designed to sit behind a reverse proxy on a private network.
