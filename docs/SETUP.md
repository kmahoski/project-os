# Local Setup

Run commands from the directory containing `pnpm-workspace.yaml`. Keep this environment fictional. The development stack contains its own users and generates disposable passwords. Use [the operations guide](PRODUCTION.md) for a real private account.

## Toolchain

| Tool | Baseline used here |
| --- | --- |
| Node and pnpm | [Node 22.24.0 LTS](https://nodejs.org/en/blog/release/v22.24.0) from `.node-version`, pnpm 9.15.9 from `package.json` via Corepack. Node 22.14 also ran the development workflow. |
| Web | [Next.js App Router](https://nextjs.org/docs/app/getting-started/installation) 16.5.3, React 19.3.1, TypeScript 5.9.3, [Tailwind CSS](https://tailwindcss.com/docs/installation/framework-guides/nextjs) 4.3.5 and the exact versions in `apps/web/package.json` and `pnpm-lock.yaml` |
| Backend | Supabase CLI 3.7.0 from pnpm, `supabase/supabase.lock`, PostgreSQL 17. The scripts use the [native local runtime](https://supabase.com/docs/guides/local-development/docker-and-native-runtimes) on Apple silicon. |
| Database tools | PostgreSQL 17.10 `psql`, `initdb`, `pg_ctl`, `pg_dump`, `createdb` and `pg_restore` on PATH. The isolated SQL and recovery tests use a private socket. Run as the normal user. |
| Native | macOS 27.2.1 on Apple silicon, Xcode 27.0 from `.xcode-version`, Swift 6.4 in Swift 6 mode, macOS 15 deployment target, [Supabase Swift 2.55.9](https://github.com/supabase/supabase-swift/releases/tag/v2.55.9). The checked-in SwiftPM resolution pins transitives. |
| Optional tooling | XcodeGen 2.46.0 for project regeneration, SwiftFormat 0.63.0 for native formatting, installed Google Chrome for Playwright, VS Code for the folder shortcut |

Check local versions with `node --version`, `pnpm --version`, `psql --version`, `xcode-select --print-path` and `xcodebuild -version`. A terminal using Command Line Tools alone needs full Xcode. For a terminal-only choice, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in that terminal. Homebrew's keg-only PostgreSQL tools can be selected with `export PATH="$(brew --prefix postgresql@17)/bin:$PATH"`. No separate Homebrew database server is needed.

The install may warn that ESLint 9 is deprecated. The pinned Next.js configuration resolves versions of the React, import and JSX accessibility plugins whose declared peer ranges end at ESLint 9. The workspace pins 9.39.5 for that reason. Recheck all three peer ranges together during the next toolchain update.

## First Run

Before signing in or testing, check the API, PostgreSQL and shadow ports in `supabase/config.toml`. On macOS, `lsof -nP -iTCP -sTCP:LISTEN` shows which processes own listening ports. A loopback address can point through an SSH tunnel. If another service owns a port, leave it running and wait for the port to become available or choose three unused ports locally. After a port change, run `pnpm db:start` for this checkout, restart the web server and rebuild the Mac app. Keep machine-specific ports out of commits.

On macOS the local scripts also use `lsof` to check the three ports before startup and when reading local credentials. They stop on a listener from a different process, a missing API or database when a running stack is required, or a mismatch between the CLI and configured ports. The check expects the pinned native runtime. It does not inspect remote endpoints or change other processes. After resolving a conflict, restart the stack in the intended checkout and rebuild both clients.

```sh
bash scripts/check-disk.sh && pnpm install --frozen-lockfile
pnpm exec supabase config validate
bash scripts/check-disk.sh && pnpm db:start
pnpm db:seed
pnpm types:check
bash scripts/check-disk.sh && pnpm dev
```

The local project ID is `project-os-demo`. The API listens on `127.0.0.1:57321`, PostgreSQL on `57322` and the shadow port is `57320`. The default web URL is [http://127.0.0.1:3000](http://127.0.0.1:3000). The native runtime is enabled in `supabase/config.toml`. It starts Auth, PostgreSQL and the Data API. The project does not need Docker, Studio, storage, realtime or local email delivery for these checks.

`pnpm db:start` starts the dedicated stack, applies pending local migrations and writes two ignored files from local CLI status. `pnpm db:env` refreshes those files without migrating. Both scripts preserve files without the generator's marker. [The web example](../apps/web/.env.example) uses `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`. [The Mac example](../apps/macos/Config/Debug.example.xcconfig) uses `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. Xcode expands `/$()/` into `//` without treating it as a comment. Restart Next and rebuild Xcode after changing configuration.

`pnpm db:seed` creates `.env.test.local` at the root. Open that file privately to see the password paired with `studio@example.test`. Sign in with this same address in both clients. `peer@example.test` has an independent workspace. Run the seed again to confirm it leaves existing projects and saved views alone. Keep the credentials file as long as the local stack exists. Never paste it into logs, bug reports or chat.

### Working on a Git Branch

The pinned CLI selects local stacks by checkout and branch. If switching branches leaves the existing development stack on `main`, you can select it explicitly for local checks.

```bash
PROJECT_OS_LOCAL_BRANCH=main pnpm types:check
PROJECT_OS_LOCAL_BRANCH=main pnpm verify
```

This option requires one existing stack for that branch in this checkout. It refuses a missing or ambiguous selection. Set it per command. It applies to local setup, migrations, tests and stop commands, so a migration would change the selected branch’s local database. Keep experimental schema changes on a separate local stack. Unset the option to use the current branch as usual.

## Run the Native App

```sh
pnpm mac:build
open build/DerivedData/Build/Products/Debug/ProjectOS.app
```

Alternatively, open `apps/macos/ProjectOS.xcodeproj` in Xcode. Choose the shared **ProjectOS** scheme and **My Mac** destination. Run with **⌘R** and test with **⌘U**. The scheme uses Debug for Run, Testing for Test and Release for Archive. Both local configurations read `Config/Debug.xcconfig`. Testing uses `io.github.kmahoski.ProjectOS.testhost`, its own sandbox and separate Keychain namespaces. The command-line tests also inject disposable local test credentials and use fixed artifact paths. Run `pnpm mac:generate` after changing `project.yml` or adding files. Retain the shared scheme and `project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.

The native app talks to the local API without a web server. Use **⌘K** to locate projects and saved views, **⌘N** to capture and **⌘F** to search the current note or prompt history when available, or focus Projects search. Use **Window → Workspace Size** to choose Compact or Standard. Use **⌘,** to change appearance and account settings. Debug is ad hoc signed and uses its own bundle identifier. macOS may ask for Keychain access after rebuilding a different binary. Sign out before replacing an ad hoc build or use stable Apple Development signing in Xcode. Leave Keychain protections enabled. If a prompt appears, verify that it belongs to your own build. No macOS login password belongs in Project OS.

## Stop or Recover

- Stop Next with **Control-C**. Quit the native app and use `pnpm db:stop` when finished. Data is retained.
- If the stack is down, use `pnpm db:start`. If starting fails, check disk and port availability first, then validate the config. CLI status may print secrets. Keep it local.
- A missing or unrecognized environment file is preserved. Compare it with the examples before adjusting it. Development scripts refuse non-loopback endpoints. Do not point them at a hosted project.
- If local seed credentials are lost, first check a private backup of `.env.test.local`. An existing Auth user will keep its previous password. Recover the existing local account by its UUID via the local admin API if necessary, using the same steps as [account recovery](PRODUCTION.md#account-recovery) on the loopback stack only. Update the ignored credentials file. Never delete and recreate an owner or reset the database as a shortcut.
- For an unrelated port conflict, choose free ports in the local config before first startup. Keep each client on the same endpoint. Changing the API origin creates a different session and local folder scope.
