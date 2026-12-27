# Verification

Use the [local setup](SETUP.md) and synthetic identities only. Run commands from the workspace root. The shared scheme uses a separate test host for Xcode and command-line tests. Stop Next before a production build. These tests never use a hosted Supabase project. Use [the changelog](../CHANGELOG.md) for release history.

## Review Checks

- In WebKit at 390 pixels wide, check that the project sort menu and all three publishing filters are at least 40 pixels tall. Edit a project and check Status and Priority at phone and desktop widths. Each menu should retain its native picker.
- Delay application scripts while opening sign-in and reloading **Settings**. The loading screen should contain no form or workspace actions. Once the scripts arrive, the first password visibility toggle and **Export JSON** click should both work. Disable JavaScript in a test browser context and check for instructions to enable it and reload.

See [release readiness](RELEASE.md) for the archive rehearsal, live accessibility, second-Mac, daily-use and distribution checks. Run `node --test scripts/stack.test.mjs scripts/release.test.mjs` to check local stack isolation and the packaging rules.

- In a disposable empty account, use **Settings → Import JSON** and the [fictional export](../contracts/recovery.json). Confirm the destination and preview counts. Cancel and verify that the workspace is still empty. Reopen, confirm and compare the leap-day target, two prompts including trailing whitespace, one archived project, the release’s repository and the saved view. Try again and check that the populated workspace blocks recovery. Use a separate empty account for the other client. See [workspace recovery](RECOVERY.md).

- With forced colors on, open the keyboard picker and move between results. Check the selected scope and command. Tab to a selected control to distinguish keyboard focus. Open a release by name and check its row, schedule filter, active tab and detail highlight. Chrome exercises these states with reduced motion enabled.
- Apply pending migrations through 009 on the local stack. Search for a name and a separate technology together. Toggle **Exact Phrase**, save the view and check the same mode on the other client. A private note should only contribute matches when explicitly enabled.
- In the keyboard picker open a release by title and format, rename a saved view with Shift+Return, and resume a kept draft. Check keyboard focus after closing. Search for a word found only in the body of the draft and verify there is no match.
- Open **View Targets** on Home. Confirm that completed and cancelled work is absent, and that target dates and release dates can differ. Combine overdue work with the next seven days, then save and reload on another client. Relative filters should follow the device across midnight. Check both sort directions with undated rows.
- Change a saved view with **Update Filters**. Compare the old and new criteria before saving. Test a competing update, a kept draft and a view that changes in another window while the local query is still open.
- Search Notes by content and Prompts by metadata. Check `v1` against `v11` using the [history fixture](../contracts/history.json). Switch projects to clear the search. Choose an older prompt in a handoff. Check network activity for the first body request only after selecting **Prompt Text**. Deselect while it is loading and confirm the preview and clipboard stay clear of that text.
- Combine state and schedule filters. Check the counts, ordering, midnight rollover, a restricted repository fallback and a release with its own URL.
- Edit a Mac handoff with prompt text selected. Undo and redo a change, then confirm that the preview and copied Markdown agree. Turn the option off, discard the edits and verify that Undo cannot restore the prompt.
- Interrupt a save and its follow-up read. Check that an unchanged draft offers one Retry action. Change the draft, check that Save stays unavailable until a refresh succeeds and review the first write before merging.
- Change two fields differently in two windows. Pick the saved value for one and merge. Check the remaining local edit before saving. Repeat after a new server revision. Leave a prompt request in flight while switching sections and check that it cannot write to the clipboard.

## Complete Pass

On the development Mac, install Google Chrome and the PostgreSQL 17 command-line tools including `pg_dump`, `createdb` and `pg_restore`. Install dependencies with the pinned pnpm version. Keep the local stack running for the suite.

```sh
bash scripts/check-disk.sh && pnpm install --frozen-lockfile
bash scripts/check-disk.sh && pnpm db:start
pnpm verify
```

The runner checks available disk space before large tasks. The default reserve is 35 GiB. Use `PROJECT_OS_MIN_FREE_GIB` to choose a different reserve for your environment. `pnpm db:seed` is needed for the persistent local demo accounts only. The automated API, Swift and browser suites create and dispose of their own test identities. For an already installed Playwright Chromium, set `PROJECT_OS_CHROMIUM=bundled`. Chrome runs the complete suite, including the native exchange and the real clipboard.

The Testing configuration builds Project OS Tests in `build/DerivedData/Build/Products/Testing` with the local configuration and an independent app identity. The test host has no automatic desktop session. A regression test checks its bundle ID and display name. When the Debug executable from this workspace is running, the verifier checks its existing signature in place and rebuilds the current source in Testing and Release. Close it first to include a fresh Debug build. `pnpm mac:build` builds the normal desktop app. Do not redirect Xcode’s Debug products directory, since its build system can remove the previous product as stale.

| Area | Individual commands and coverage |
| --- | --- |
| Schema | `pnpm exec supabase config validate`, `pnpm types:check`, `bash scripts/sql-unit.sh types --check`. Compare the migrated catalog and invoker view columns to checked-in client types. |
| SQL | `pnpm test:sql`. Starts an empty, socket-only PostgreSQL 17 cluster, applies all migrations, runs assertions in a transaction, removes that temporary cluster. Auth claim helpers substitute for the gateway only in this isolated test. |
| Workspace import | `pnpm test:sql` and `pnpm db:test` check malformed files, foreign references, authentication, atomicity, concurrent confirmations and retry receipts. The browser and Mac suites share the exported fixture. |
| Recovery | `pnpm test:restore`. Dumps a new synthetic database, restores it into a second fresh database, compares every exported business field and checks receipts, foreign references and owner isolation. |
| Supabase | `pnpm db:test`. Real local Auth and Data API. Anonymous and two-account access over all seven views, write and read functions, forged ownership, foreign references, simultaneous edits, concurrent prompt saves, 1,006 matching projects paged and 1,007 exported. |
| Web | `pnpm format:check`, `pnpm lint`, `pnpm typecheck`, `pnpm test`, `pnpm build`. No migration in any build. |
| Native | `pnpm test:contract`, `bash scripts/check-native-source.sh`, `pnpm mac:build`, `pnpm mac:release:check`, `pnpm mac:test`. Swift contract, Debug signature check in the full runner, unsigned Release compilation, functional and layout tests. Xcode alone skips tests needing injected accounts. |
| Development browser | `pnpm test:e2e` starts or reuses the loopback dev server on 3000. Use this only with this workspace's dev server. |
| Production browser | After `pnpm build` run `PROJECT_OS_E2E_PRODUCTION=1 pnpm test:e2e`. Playwright starts and stops `next start` on port 3001 with the local Supabase configuration. |

The tests include [automated accessibility checks](https://playwright.dev/docs/accessibility-testing) in 33 states including project targets, saved view updates, history search, prompt selection, sign-in, populated workspaces, the filtered phone queue, a missing repository, a narrow conflict review, note selection and recovery of a deleted note. They check selected WCAG A and AA rules and exercise real keyboard interactions. Use a screen reader and manual inspection as well before broad distribution. No automated scan demonstrates full accessibility conformance.

The browser suite covers an interrupted update followed by peer edits, explicit prompt review, archiving the only record on the last page, refresh failures and an unavailable repository in another tab. The shared Swift and browser fixtures exercise redacted URLs, email addresses and exact text. The Mac tests check independent refresh failures and Unicode edits.

If an unrelated service uses the default web port, leave it running. Choose an unused, unprivileged port, for example with `PROJECT_OS_E2E_PORT=3101 pnpm verify`. The browser runner starts its own server on that port. Test pages can request only that web origin and the local API. This setting leaves the database ports and app configuration unchanged.

## Additional Browser Engines

Run these after a successful production build with the same local configuration. Install the two Playwright engines in an isolated ignored directory. Keep the browser runs sequential. The exchange scenario uses Chrome's clipboard permissions and stays in the primary suite.

```sh
export PLAYWRIGHT_BROWSERS_PATH="$PWD/build/test-browsers"
bash scripts/check-disk.sh && pnpm --filter @project-os/web exec playwright install firefox webkit
bash scripts/check-disk.sh && PROJECT_OS_E2E_PRODUCTION=1 PROJECT_OS_BROWSER=firefox pnpm test:e2e --grep-invert @smoke
bash scripts/check-disk.sh && PROJECT_OS_E2E_PRODUCTION=1 PROJECT_OS_BROWSER=webkit pnpm test:e2e --grep-invert @smoke
unset PLAYWRIGHT_BROWSERS_PATH
```

The full pass builds the Testing configuration before starting the browser. Use `bash scripts/mac.sh build-for-testing -quiet` ahead of a standalone smoke test to prepare a cold checkout. The live exchange keeps its own time limit.

The browser runner suppresses automatic failure snapshots and discards per-test output. A snapshot taken during sign-in can contain a disposable password. Use the test name and assertion location to reproduce a failure. Keep any extra diagnostics local and remove them before sharing.

Run the primary suite with `PROJECT_OS_REVIEW=1` for images. Omit that setting for the extra engines to retain the same Chrome review set.

## Two-Client Smoke Test

```sh
pnpm test:smoke
```

This real browser → SwiftUI test host → browser run uses a new local identity. Chrome creates a name-only draft and stores the first exact Unicode fixture and a named search. The browser uses UTC+14. The Xcode test host signs in via the Swift SDK, reads the same UUID and day, checks the saved filter and appends version two. It saves two AI tools, Xcode, technologies, a next action, an original chat and a note. It verifies restoration and signs out. The browser refreshes, checks the fields, restores version one as version three and compares the actual browser clipboard. It confirms opt-in handoff sections, export, sign-out and the protected direct URL. A skipped Xcode test fails this proof.

For a manual repeat, use `studio@example.test` on both devices and a new fictional name. Open `.env.test.local` privately for its password.

1. In the browser press **⌘K** or **Ctrl+K**, choose **New Project** and enter a name. Record the displayed calendar date and UUID in the detail URL. Save a multiline prompt with a code fence and Unicode.
2. Stop the web server with **Control-C**. In the Mac app press **⌘F**, select the project, then edit Overview, Organization and Tools & Stack before saving. Add an original conversation, a dated note, and a second prompt. Closing and reopening the Mac app should restore your signed-in account.
3. Restart `pnpm dev`, reload the original route and verify every edit. In Prompts restore the first version. Check the exact text with **Copy Prompt**, including leading spaces and the final newline. In **Copy Handoff**, verify that notes, prompt and URLs are absent initially. Select each explicitly. Edit before copying.
4. On two tabs edit the same next action. Save the first. The second should retain its text and show current server values. Try merge and explicit reload separately. Use browser offline mode to test retry. Sign out and verify protected URLs show Sign In.
5. In Projects combine a status, a technology and multiple tools. Check that selected tools match as alternatives. Save and open the search from the other client. Search an unusual word occurring only inside a note. Toggle deep search and confirm the result changes.
6. Add private and public repositories to a research project. Add a GitHub release referencing the companion without duplicating its URL. Only the Live Public release contributes to the public count. Add a book with Kindle, paperback and hardcover dates, no technical fields, and different release states. Archive, check the queue, then restore. All three records should return unchanged.
7. Open the same dated note in two windows. Change the text in one, delete the note from the other, then refocus the first. Choose **Use as New Note**. Verify the date and text, then save. Confirm the note has a new UUID and revision one in the web export. Try the same with a repository after choosing a different primary. The new primary should stay in place.

## Native Folders and Layout

- Use a disposable folder containing a harmless text file. From Resume choose **Link Folder**, quit and reopen, then try **Copy Path**, **Reveal in Finder** and **Open in VS Code**. Move the folder, refresh and confirm the bookmark follows or offers relinking. Make the destination unavailable and check the message. Relink, unlink and verify the file is still present.
- Check the authenticated JSON export for the unique test folder name, path and bookmark data without printing the export. Use a fresh macOS account or second Mac with the same backend identity to test a genuinely separate installation. The web exchange signs in twice in separate Testing processes. The second resolves the first process’s sandbox bookmark, confirms a fresh preference suite has no link and checks the file survives unlinking. The browser checks a real export while the link exists. This still leaves the physical device check open. They also create a real security-scoped bookmark, move the temporary directory, handle a missing directory, relink and check that unlinking leaves a file untouched. The missing-editor test supplies an empty lookup result to avoid modifying installed apps.
- The native accessibility tests inspect the Testing app’s own AX tree in a fixture window. They check navigation, results, selection, split view, handoff controls and release fields, and press the date buttons. The hosted sidebar test sends Up and Down directly to its own AppKit table in the test window. The search test uses its own field editor to check Down, Return and Escape. Neither test needs system-wide input access. Verify these interactions with VoiceOver on a live Mac when available. With the rotor, find Workspace navigation and the named results in both wide and compact layouts. Select a saved view, then a project. In the editor, prompt preview and Copy Handoff sheet, find the heading, inspect fields and toggle states, close the sheet and confirm focus returns to the workspace. Check Search or Jump for its keyboard instructions.
- Exercise **Window → Workspace Size → Compact** and **Standard**, both themes, long names, search, keyboard capture, unsaved edits and activation. `pnpm mac:review --interactive` opens the real root view in a separate 740-point XCTest window with temporary seeded data. Add `--wide` for a 1,240-point window. Click the Projects column headers and confirm the sort menu reflects the field and direction. Select a project, move between rows with the arrow keys and verify Resume follows the selection. Close the review window with **⌘W**. It times out after five minutes. The app-level menu and Settings scene belong to the normal standalone app.
- `pnpm mac:review` exports the native test's AppKit renders using the JSON fixtures, including light/dark layouts, formatted notes and sheets. Each host window must have the requested width and height. Cached rendering may omit system vibrancy or selection materials. Check live windows as well.
- Use `PROJECT_OS_REVIEW=1 pnpm verify` to retain the latest review images. Web coverage includes 320, 390, 768, 899, 900, 1,024, 1,440 and 1,920 CSS pixels. Check list scroll, selection, focus, long names, keyboard command navigation and phone dialogs.

## Artifacts and Maintenance

Build products reuse `build/DerivedData`. Xcode tests replace `build/latest-ProjectOS-macOS.xcresult`. Playwright owns `build/playwright`. Review exports replace `build/review/web` and `build/review/mac`. Keep these paths ignored. Before another large run remove only superseded outputs you generated. Never remove a user data store. For optional native formatting run `swiftformat --lint apps/macos/ProjectOS apps/macos/ProjectOSTests --cache ignore`. Regenerate the Xcode project with `pnpm mac:generate` after changing the target layout. Check the shared scheme and SwiftPM lock after regeneration.
