<p align="center"><img src="apps/web/app/icon.svg" width="64" alt=""></p>

<h1 align="center">Project OS</h1>

<p align="center"><strong>Pick up a project right where you left it.</strong></p>

<p align="center">
  <a href="#quick-start">Quick Start</a> ·
  <a href="docs/ARCHITECTURE.md">Architecture</a> ·
  <a href="docs/VERIFICATION.md">Verification</a> ·
  <a href="docs/PRODUCTION.md">Self-Hosting</a> ·
  <a href="CHANGELOG.md">Releases</a>
</p>

Project OS is a self-hosted workspace for software, research and publishing. Open a project to find your next action, the conversation that started it, the latest note, a versioned prompt, the repository and the next release. Use it on the web or in a native Mac app.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/workspace-dark.png">
  <img src="docs/images/workspace-light.png" alt="Project OS showing the next action for Margin Notes, favorites, recent work and upcoming book releases" width="100%">
</picture>

*The screenshots use the fictional projects included in the local setup.*

## A Week Away From a Project

1. Press **⌘K** on Mac or **Ctrl+K** on the web to find a project, release, saved view or kept draft. Use the arrow keys and Return to open a match. **Shift+Return** on a saved view opens Rename.
2. **Resume Project** brings together the next action and the context for it. On Mac, link a folder once to reveal it in Finder or open it in VS Code. Folder links stay on that Mac.
3. Use **Copy Prompt** for the exact stored text, including whitespace. **Copy Handoff** opens editable Markdown with private links, notes and prompt text excluded by default. No AI account or API key is required.
4. Find a release by project, title, format or version in **Publishing Queue**. Combine a release state, channel and visibility with a date range. **Next 7 days** includes today and the following six days. Press Return in the search field to open the first match. A live public notebook can sit alongside a private research repository. Kindle, paperback and hardcover editions can each have a different release date. The queue never publishes anything.

Search Projects for a name and tool together, such as `Atlas C++`. Choose **Exact Phrase** for consecutive text. Existing saved searches keep their original matching behavior. Include notes and prompts only when needed.

**Plan the week.** Home shows the first three open project targets. Select **View Targets** to see them all. In Projects, combine **Overdue** and **Next 7 days** to include late work and the week ahead. Choose **Update Filters** from a saved view’s menu to review and save the new criteria. Relative dates move with your local calendar.

**Find earlier work.** Search Notes by text or date, and Prompts by tool, summary, date or version (for example, `v2`). Prompt search leaves the full text closed. In **Copy Handoff**, choose a version before selecting **Prompt Text**. Check the preview before copying.

## Quick Start

**Recover a workspace.** Export a private JSON file in web Settings. On the web or Mac, open **Settings → Import JSON** to preview the file and restore your records into an empty account. Check the destination and counts before confirming. [See the recovery guide](docs/RECOVERY.md) for file limits and what changes.

> **Upgrading an existing installation?** Apply pending migrations in order through [009](supabase/migrations/20261227000900_workspace_recovery.sql) before updating either client. Migration 007 adds cross-field search and repository labels. Migration 008 adds target date filters and sorting. Migration 009 adds workspace recovery. Update both clients before saving a view with **Today**, **Overdue** or **Next 7 days**. Older clients cannot supply the local calendar day these windows need. For local development, `pnpm db:start` applies pending migrations. For hosted databases, follow the [production guide](docs/PRODUCTION.md).

The verified development environment uses Apple silicon, Node 22.24.0, pnpm 9.15.9, PostgreSQL 17 command-line tools on your PATH and Xcode 27 for the Mac app. The web app can run independently. The pinned Supabase CLI runs the local backend. See [setup and prerequisites](docs/SETUP.md) for details.

```sh
git clone https://github.com/kmahoski/project-os.git
cd project-os
bash scripts/check-disk.sh && pnpm install --frozen-lockfile
bash scripts/check-disk.sh && pnpm db:start
pnpm db:seed
bash scripts/check-disk.sh && pnpm dev
```

Open [Project OS](http://127.0.0.1:3000). Sign in as `studio@example.test` using `PROJECT_OS_PASSWORD` from the generated, ignored `.env.test.local` file. Keep the password private. The seed creates five example projects on an empty workspace and preserves existing records.

### Open the Mac App

In another terminal at the repository root, run the following commands.

```sh
pnpm mac:build && open build/DerivedData/Build/Products/Debug/ProjectOS.app
```

Or open `apps/macos/ProjectOS.xcodeproj`, choose **ProjectOS** and **My Mac**, and press **⌘R**. Sign in with the same demo account. Press **⌘N** to capture a project by name, **⌘F** to search or **⇧⌘N** to add a note.

Keep Supabase running while using either app. Stop Next with **Control-C**. Use `pnpm db:stop` to stop the local backend and retain data. Restart with `pnpm db:start`.

## How It Works

```mermaid
flowchart LR
  Web["Web · Next.js"] --> Auth["Supabase Auth"]
  Mac["macOS · SwiftUI"] --> Auth
  Web --> API["Supabase Data API"]
  Mac --> API
  API --> DB[("PostgreSQL · owner policies")]
  Mac -. "device only" .-> Folder["Folder bookmark"]
```

Both clients use one Supabase identity and read the same records. The Mac client works with Next stopped. Writes check revisions before saving. If another window changed a record, compare the values and choose **Use saved** for individual overlapping fields before merging. Reload discards your edits after confirmation. Drafts stay in memory, so save before closing.

| Directory | Contents |
| --- | --- |
| [apps/web](apps/web) | Next.js App Router, TypeScript, React, Tailwind CSS and Radix |
| [apps/macos](apps/macos) | SwiftUI, AppKit, Swift Package Manager and the shared Xcode scheme |
| [supabase](supabase) | Local configuration, ordered migrations, owner policies and database tests |
| [contracts](contracts) | Shared fixtures for dates, prompt text, models and handoff privacy |
| [scripts](scripts) | Local setup, type generation, recovery checks and test runners |

## Verify a Change

With the local backend running, `pnpm test:smoke` exchanges a draft and Unicode prompt versions between Chrome and the native test host. For the complete pass, stop Next first and run `pnpm verify`. See [verification](docs/VERIFICATION.md) for individual checks.

## Privacy and Hosting

Use your own Supabase project for real work. Follow [production operations](docs/PRODUCTION.md) to disable public signups, configure the web and Mac clients, apply migrations separately and rehearse recovery. The web export includes private text, archived records and prompt history. You can [restore it to an empty workspace](docs/RECOVERY.md). Keep independent encrypted database backups. See [release readiness](docs/RELEASE.md) before distributing a Mac build.

- [Recover an empty workspace from a JSON export](docs/RECOVERY.md)
- [Architecture and data model](docs/ARCHITECTURE.md)
- [Contributing](CONTRIBUTING.md) · [Roadmap](ROADMAP.md) · [Security policy](SECURITY.md)

## License

Project OS is available under the [MIT License](LICENSE). See the notices for [Lucide](docs/LUCIDE-LICENSE.txt) and [Geist](apps/web/public/licenses/geist.txt).
