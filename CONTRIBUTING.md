# Contributing to Project OS

Start with [local setup](docs/SETUP.md). Try **Margin Notes** and the three book formats in the local examples. Read [architecture](docs/ARCHITECTURE.md) before changing a data boundary.

## Make a Change

1. Describe the user problem in an issue using fictional data. Report security concerns [privately](SECURITY.md).
2. Create a branch from `main`. Keep each pull request focused on one change and add a regression test for a bug.
3. Preserve the workspace lockfile, Xcode shared scheme and Swift package resolution. Use `apps/macos/project.yml` and `pnpm mac:generate` for project changes.
4. For shared behavior, add a new migration and update both clients together. Apply it only on the local development stack. Run `pnpm types`, `pnpm types:check`, `pnpm test:sql`, `pnpm test:restore` and `pnpm db:test`.
5. Check your diff for credentials, private URLs, personal paths and large output. Submit a pull request with a short explanation and the checks you ran.

## Test the Workflow

For a web change, start with the following checks.

```sh
bash scripts/check-disk.sh && pnpm format:check
bash scripts/check-disk.sh && pnpm lint
bash scripts/check-disk.sh && pnpm typecheck
bash scripts/check-disk.sh && pnpm test
```

For a native change, run `pnpm test:contract`, `pnpm mac:build` and `pnpm mac:test`. Test the affected views with the keyboard, long titles, compact windows and both themes.

The [verification guide](docs/VERIFICATION.md) describes the full `pnpm verify` pass and targeted alternatives. The pull request workflow covers the web build, isolated database tests, model drift and native compilation. Local tests add the real Supabase gateway, browser behavior and the two-client exchange. Document any checks you could not run.

Keep fictional fixtures small. Do not submit personal project files, build folders, screenshots with real account data, signing assets or local configuration.
