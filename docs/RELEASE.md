# Release readiness

Use a clean checkout and fictional records. Keep a private record of the commit, app version and build, hardware, macOS and browser versions, each result, and a short reproduction for any failure. Do not attach exports, account names, logs, bookmarks, signing details or screenshots of real work. Leave a check open until someone has performed it on the intended build.

## Repeatable local checks

1. Follow [local setup](SETUP.md) and [verification](VERIFICATION.md) in a fresh directory. Stop the development server. Keep the dedicated local stack running. Run `pnpm verify` from the repository root. If Debug is open, close it first for a fresh Debug build.
2. Run `bash scripts/check-disk.sh && pnpm mac:rehearse`. This builds the shared **ProjectOS** Release scheme with empty client settings, signs a disposable copy ad hoc and unpacks a ZIP. It checks the installed name, identity, versions, minimum OS, Intel and Apple silicon slices, resources, privacy manifest, signature, sandbox entitlements and hardened runtime. It removes its temporary archive and ZIP on completion. Nothing is submitted or installed.
3. Rebuild the web app without either public variable in a clean checkout. Confirm the connection instructions appear. A partial pair, placeholder key or secret key must stop the build. Do not use real secrets to test rejection. Debug and Testing use local HTTP. A configured Mac Release uses an HTTPS origin and a publishable key. An unsigned compilation can run disconnected.

## Human acceptance

| Check | Exercise | Expected result |
| --- | --- | --- |
| Live VoiceOver | On an isolated desktop with fictional data, navigate the sidebar and results in both widths. Use the rotor, open a project, add and clear planned and actual dates, then close the editor. Open a prompt preview and Copy Handoff. | Announcements distinguish selection, headings, field names, both dates and privacy toggles. Closing sheets returns focus to the workspace. Private prompt text needs explicit selection. |
| Web keyboard | Search, sort, remove filters one by one and change pages. During a slow page change, Tab away. Repeat in forced colors. | The result count and sort are announced. Focus follows remaining filters or returns to Filters. A new page focuses its first project only if the user stayed in the list. |
| Two physical Macs | On two fresh installations, use the same test account and project on an isolated development backend. Link a disposable folder on A. Quit and relaunch. Open the same project on B, link a different folder, then unlink it. | Both clients see the same project edits. B initially has no association. A retains its own link. Unlinking preserves files. No path or bookmark appears in the web export. |
| Recovery | Use the [recovery procedure](RECOVERY.md) on a second installation with a separate, empty test account. Cancel once, restore once, then try again. | Cancellation writes nothing. Counts, links, dates and prompt versions survive. Recovery refuses a populated destination. Folder links stay local. |
| Daily use | Over several sessions, resume a kept draft, find an older project, check targets across midnight, resolve a two-window edit and prepare a handoff. Repeat at a representative library size. | Record the task, where the user hesitated, lost focus, retried or abandoned it, and any incorrect or missing data. Recheck any fix with the user. |

The local stack binds to loopback. Two independent seeds do not share an identity. Use a controlled test setup that gives both clients access to the same local service without exposing the database or weakening client checks. Never use a live workspace for these exercises.

## Developer ID distribution

Only an authorized release operator should perform these steps. A local rehearsal leaves signing, notarization, Gatekeeper and installation checks open.

1. Confirm the intended commit, version and unique build number. Use the [production configuration](PRODUCTION.md#mac-release) for the intended environment. Keep project changes in `apps/macos/project.yml`, regenerate via `pnpm mac:generate` and review the diff. Use the shared **ProjectOS** scheme and **Product → Archive** with a generic Mac destination. Export a universal Developer ID Application build with a secure timestamp and hardened runtime.
2. Supply `PROJECT_OS_RELEASE_TEAM` and the approved web values `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` through the operator’s environment. Set `APP` to the exported application path. Run `pnpm mac:distribution:check "$APP"` from this checkout. This reads the app in place, checks its [signing requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements), team, entitlements and embedded settings. It does not load web environment files or submit the app.
3. With explicit approval, follow [Apple’s notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/) and [ticket stapling procedure](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). Wait for acceptance, staple to the app and rebuild the delivery ZIP from the stapled app. Preserve the signature.
4. Extract the final ZIP on a clean Mac. Point `APP` at that copy and repeat the distribution check. Run `xcrun stapler validate "$APP"` and `syspolicy_check distribution "$APP"`. Test the delivered, quarantined download using Finder with Gatekeeper enabled. Check first launch, restart, upgrade and coexistence with other installed editions. Do not bypass a system warning.
