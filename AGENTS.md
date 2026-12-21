# Contributing to Project OS

- Work in the monorepo root using pnpm and the shared `ProjectOS` Xcode scheme. Start with [local setup](docs/SETUP.md) and [architecture](docs/ARCHITECTURE.md). Follow `apps/web/AGENTS.md` for the installed Next.js version.
- Use fictional fixtures with the dedicated local Supabase stack. Never reset an existing database, use a hosted environment for tests or publish as a side effect of development. Keep credentials, personal text, folder bookmarks and build products out of Git and logs.
- Add ordered migrations for schema changes. Preserve ownership policies, idempotency and revision checks. Regenerate both clients with `pnpm types` and test their behavior against the common fixtures. Keep builds independent of migrations.
- Keep SQL dates as calendar days. Fetch full prompts only on request. Private context requires explicit selection for handoffs. Mac folder links always stay on the device.
- Change the XcodeGen spec before regenerating the project. Keep package locks, the shared scheme and the isolated test configuration. Reuse fixed output paths and check disk space before large runs.
- See [verification](docs/VERIFICATION.md) for targeted tests and the complete local pass. Update the relevant documentation for changed behavior.
