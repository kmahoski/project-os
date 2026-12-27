# Production Operations

This is a manual runbook for a future rollout. This repository's verification used local services only. No hosted database, domain, deployment, billing change, or distribution signing was configured.

## Supabase

1. Choose a dedicated hosted project with PostgreSQL 17 compatibility. Record the project reference, HTTPS API origin, deployment region and backup policy in your private operations records. Use a separate provider administrator login protected by MFA.
2. In [Auth settings](https://supabase.com/docs/guides/auth/general-configuration), leave email and password enabled. Disable **Allow new users to sign up** and **Allow anonymous sign-ins**. Disable unused providers. Set the Site URL to the exact production HTTPS origin and restrict allowed redirect URLs to paths you control. These clients use direct password sign-in. They have no public registration or password reset callback.
3. In [Data API settings](https://supabase.com/docs/guides/api/securing-your-api), expose only `public`. Keep `project_data` private. Preserve all invoker, table privilege and owner policy checks in the migrations. Keep request bodies, parameters and sensitive headers out of logging and analytics.
4. Verify changes on a separate local stack using [the test instructions](VERIFICATION.md). Take a recoverable backup before changing an existing hosted project. Use an authorized operator's terminal with the locked CLI version. Supply the intended reference yourself. Keep database passwords and access tokens out of history, command arguments and CI logs.

```sh
pnpm exec supabase login
export PROJECT_REF='replace-with-verified-project-reference'
pnpm exec supabase migration list --remote="$PROJECT_REF"
pnpm exec supabase db push --remote="$PROJECT_REF" --skip-vault --dry-run
```

Review every pending migration and the selected target. Stop if history differs or the operation is unexpected. The following command **changes that hosted database**. Run it separately only when the change is approved.

```sh
pnpm exec supabase db push --remote="$PROJECT_REF" --skip-vault
pnpm exec supabase migration list --remote="$PROJECT_REF"
```

5. In Authentication → Users, provision and confirm one email/password user. Store a unique password in a password manager. Record its UUID privately. Never apply the development seed to this account. Confirm signup and anonymous sign-in are disabled before use.
6. Obtain the project URL and [publishable key](https://supabase.com/docs/guides/getting-started/api-keys). These are the only two application configuration values. Never put a secret key, service-role JWT, database password or administrator token in either client.

## Web on Vercel

Import the repository with **Root Directory** set to `apps/web` and the **Next.js** framework preset. Allow access to workspace files outside that directory so the root lock and pnpm workspace are available. Select Node 22.x and pnpm 9.15.9 per the root `packageManager`. Vercel controls the platform's Node patch version. See [monorepos](https://vercel.com/docs/monorepos) and [build settings](https://vercel.com/docs/builds/configure-a-build).

- Use the workspace install with its frozen lock. For an explicit override from `apps/web`, use `cd ../.. && pnpm install --frozen-lockfile`.
- The build command from `apps/web` is `pnpm build`. Keep the Next.js output defaults. No migration, local Supabase command, seed, Apple build or administrative credential belongs in this build.
- Set [environment variables](https://vercel.com/docs/environment-variables) in **Production** only. Use `NEXT_PUBLIC_SUPABASE_URL=https://your-project.supabase.co` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_replace_me` with actual values. Rebuild after a change. Both are bundled for the browser.
- For previews, omit both variables to show the disconnected state or use a separate disposable Supabase project and test users. Protect preview access. Never share production keys, accounts, redirects or data with previews. Never use local seed or admin scripts on a remote service.
- Verify the exact final HTTPS domain and Supabase Site URL agree. Check sign-in, refresh, a direct `/projects/<uuid>` URL, cache headers, sign-out and access after sign-out. Preserve private, no-store responses through every proxy. Keep search and private text out of analytics.

## Mac Release

Follow [release readiness](RELEASE.md) for the offline archive rehearsal, acceptance checks and signed export validation. Both clients support an unconfigured source build. Provide a complete origin and publishable key together for a connected build. Keep privileged credentials out of all public variables. Never build a Release archive with a local endpoint.

Copy `apps/macos/Config/Release.example.xcconfig` to `apps/macos/Config/Release.local.xcconfig`, which is ignored. Set it to the **same** hosted project as production web.

```xcconfig
SUPABASE_URL = https:/$()/your-project.supabase.co
SUPABASE_PUBLISHABLE_KEY = sb_publishable_replace_me
```

Choose the shared **ProjectOS** scheme in `apps/macos/ProjectOS.xcodeproj` and verify the team and signing identity in Signing & Capabilities. Keep permanent project changes in the XcodeGen spec. Retain the app sandbox, outgoing network client, selected-folder read access, app-scoped bookmarks and hardened runtime. Use a bundle identifier controlled by your team. Keep Debug and Release identifiers distinct. Changing an identifier, endpoint or signing requirement can affect Keychain and bookmark access.

Use **Product → Archive** with Release after verifying the target environment. Use the distribution and notarization path for your signing program. This project does not upload or distribute builds. Check the installed application with the one production owner and a harmless record. Refresh it in both clients. Check that a fresh Mac has no local association until a folder is chosen. A local unsigned Release compilation only tests compilation and resource assembly.

## Account Recovery

1. Authenticate to the trusted Supabase administrator account. Verify the project and the existing user's email and UUID. Recover administrator access with the provider first if necessary.
2. Use an authorized administrator environment to update the password for that existing UUID. Supabase documents [admin.updateUserById](https://supabase.com/docs/reference/javascript/auth-admin-updateuserbyid). Obtain the replacement password and admin credential from a secure input or secret manager. Keep both out of the browser, project files, command line and logs. **Do not delete or recreate the owner.** Its shared records depend on that UUID and cascade on deletion.
3. Revoke prior sessions through the administrator controls, particularly after suspected compromise. Allow for access tokens already issued until expiry. Sign out on each device and sign in with the updated password. Verify the original project UUIDs and private export. If a provider key was exposed, follow the provider's rotation procedure and review access.

## Backup and Restore

For a single account’s content, use [workspace recovery](RECOVERY.md) with an empty destination. New IDs are assigned. Use the server procedure below when you need to preserve identities, original record URLs, migration history or retry receipts.

- Verify the project's [managed backup retention and recovery options](https://supabase.com/docs/guides/platform/backups) before relying on them. Keep independent encrypted copies with restricted access and a documented retention schedule. Record when a restore was last tested. Treat the entire backup as sensitive.
- For a portable snapshot, follow [Supabase's backup and restore procedure](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore). Pause writes for a consistent set. In an encrypted directory outside the repository, retain the roles, schema and data dumps, including the original Auth identities and `project_data`. Retain migration history separately. Preserve provider settings, redirect URLs and signing information securely. Review the output for omitted schemas. A JSON export by itself is insufficient for server recovery.

The following example uses the pinned CLI's explicit target syntax. Set `BACKUP_DIR` to a new, private directory on encrypted storage. Keep terminal output private.

```sh
(
  set -eu
  umask 077
  : "${PROJECT_REF:?Set the verified source reference}"
  : "${BACKUP_DIR:?Choose a fresh encrypted backup directory}"
  mkdir "$BACKUP_DIR"
  pnpm exec supabase db dump --remote="$PROJECT_REF" --role-only --file "$BACKUP_DIR/roles.sql"
  pnpm exec supabase db dump --remote="$PROJECT_REF" --file "$BACKUP_DIR/schema.sql"
  pnpm exec supabase db dump --remote="$PROJECT_REF" --data-only --use-copy --file "$BACKUP_DIR/data.sql"
  pnpm exec supabase db dump --remote="$PROJECT_REF" --schema supabase_migrations --file "$BACKUP_DIR/history_schema.sql"
  pnpm exec supabase db dump --remote="$PROJECT_REF" --schema supabase_migrations --data-only --file "$BACKUP_DIR/history_data.sql"
  (cd "$BACKUP_DIR" && shasum -a 256 *.sql > SHA256SUMS)
)
```

- To recover, freeze writes, preserve the incident state and choose a known-good backup or recovery point. Prefer restoring to a fresh isolated target. Verify checksums, compatible extensions and database version. Follow the provider procedure to restore roles, schema, data and migration history in order. Do not restore on top of your only copy. Reapply Auth and Data API settings. Review grants and RLS before permitting client access.
- Compare user IDs and record counts including archived projects, prompt versions and saved views. Verify representative timestamps, exact Unicode, release references, receipt replay and denied cross-owner reads. Verify both clients before switching endpoints. Preserve the previous environment for rollback. A changed origin requires sign-in and local relinking.
- `pnpm test:restore` rehearses a logical dump and restore with synthetic data and PostgreSQL claim helpers in a disposable cluster. The hosted recovery path must be rehearsed separately. Web Settings → Export JSON creates a private file for [restoring shared records to an empty workspace](RECOVERY.md). A portable restore assigns new IDs. It excludes Auth, local associations and request receipts.
