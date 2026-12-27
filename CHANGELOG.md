# Changelog

## Unreleased

- Make the sort menu, publishing filters and form menus easier to use in WebKit. On narrow screens the sort and publishing menus are at least 40 pixels tall.
- Wait for the web controls to be ready before showing the sign-in form or workspace. A slow first load can no longer drop the first click or submit the form without its handler.
- Show one Retry action if a web save and its follow-up check both fail. An unchanged draft can retry safely. Editing the draft requires a successful check for newer changes.
- Keep keyboard focus when removing web filters or changing pages. Screen readers can identify the result count and sort order, both Mac search fields and each date action.
- Check client settings before building. Both clients reject port zero. The Mac Release app uses its display name as the filename. See [release readiness](docs/RELEASE.md) for a local archive rehearsal and checks on a signed export.

- Apply migration 009 before updating. In web or Mac Settings, preview a version 1 JSON export and recover an empty account. Review counts before confirming. Recovery assigns new IDs, reconnects records, preserves prompt versions and lets you retry an interrupted confirmation safely. [Read the recovery guide](docs/RECOVERY.md).

## 0.3.0 · 2026-12-27

- Apply pending migrations in order through 008 before updating either client. Filter and sort projects by target date. Home shows the next open targets separately from release dates.
- Review and update the filters of a saved view. If another window has changed it, compare the two versions before saving.
- Find notes and prompt versions in the current project. Choose a specific prompt for a handoff and opt into its text separately. Cancel pending reads when switching context.
- Keep Undo and Redo in sync with Save and Copy in Mac text editors. Clear the previous edit history when replacing a document or discarding a handoff preview.
- Identify open web sections by their tab titles. Navigate directly to the project list or detail region with assistive technology.
- Keep the selected tab, filter, command and release visible in forced colors. Keyboard focus on a selected control uses a double outline.
- Compile the native test host before the timed browser exchange. Suppress automatic page snapshots with temporary sign-in values on browser test failures.
- On macOS, check the configured local Supabase ports before starting the development stack or connecting tests.
- Project search can match words across fields. Exact Phrase preserves consecutive text and older saved views keep their matching mode.
- Jump straight to a release, reopen a kept draft or rename a saved view from the keyboard picker.
- Combine state and date filters in the publishing queue. See matching counts, sort unfinished work by date and identify links that open repositories.
- Compare overlapping changes field by field. Keep local edits or choose individual saved values before merging. A confirmed write remains visible after a lost reply.
- Cancel a pending web prompt copy when the context changes. Preserve edits made while a handoff copy is waiting for permission.
- Name the Mac sidebar and results for assistive technology. Find editor, prompt and handoff headings and keyboard help in Search or Jump.
- Choose an unused browser test port with `PROJECT_OS_E2E_PORT`. Limit test page requests to the selected web origin and the local API.

## 0.2.0 · 2026-12-22

- Apply migration 006 before updating the clients. It adds an owner-only receipt check for interrupted saves. Merging now preserves subsequent edits, including a field changed back to its starting value.
- Prompt revisions stay closed until requested, including when another window saves a new version. Merging a link type change clears an incompatible original conversation flag.
- Search releases by project, title, format, version and other visible metadata. Filter by release state, upcoming work, due today, overdue or unscheduled. These filters use your local calendar and keep Live and Retired items out of upcoming work.
- Show the releases using each repository, let you edit their links before removal and keep drafts recoverable when a repository disappears. A public release without its own URL flags a restricted repository destination.
- Use the editor footer or the save shortcut to find an offscreen conflict, deleted record or missing repository. Reviewing it leaves the draft untouched.
- Keep the previous page reachable after archiving the last result. Stale searches no longer open the wrong row. A partial refresh preserves successful updates and identifies unavailable data.
- Read longer next actions and publication details on small screens, see the active sort on Mac and return to the same field after choosing **Continue Editing** on the web.
- Choose the latest note, a specific entry or the full history in a handoff. The preview also masks common bare domains, email addresses and nested URLs. Review it for sensitive text before copying.
- Select an existing local development stack from a different branch in the same checkout with `PROJECT_OS_LOCAL_BRANCH`. See [local setup](docs/SETUP.md).
- Preserve exact Unicode edits on Mac, including changes between composed and decomposed accents, and allow Unicode characters in validated web link paths.

## 0.1.0 · 2026-12-21

First public source release of Project OS.

- **Resume a project** from Home, favorites or the searchable library. See the next action, latest note, prompt history, original chat, primary repository and planned release.
- **Manage context** with dated Markdown, immutable prompt versions, exact prompt copying and an editable handoff. Notes, prompt bodies and private links start excluded.
- **Track publications** separately from project status and repository visibility. Different editions of the same book can have independent dates and release states.
- **Work across devices** with Next.js, native SwiftUI, Supabase Auth and PostgreSQL. The Mac app can link a local folder without syncing it.
- **Preserve work** with conditional writes, safe retries, conflict review, draft recovery and owner-only JSON exports.

### Before You Install

Start with [the local guide](docs/SETUP.md). There are five ordered migrations. A web build never applies them. Use an isolated development stack with fictional examples.

This release distributes source. Build the Mac app in Xcode or from the terminal. Drafts stay in memory. Save before quitting. Review exports and the clipboard as private material.
