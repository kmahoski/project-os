# Architecture and Decisions

Both clients sign in through Supabase Auth and call the Data API directly. PostgreSQL is authoritative. Next.js serves the authenticated web shell and refreshes browser cookies. The Mac uses the Swift SDK independently. There is no background file service, second database, AI call, analytics integration or publishing job.

## Shared Contract

The ordered files in [supabase/migrations](../supabase/migrations) create a private `project_data` schema. Only `public` is in the Data API schema list. Keep that boundary when setting up a hosted project.

| Relation          | Rules                                                                                                                                                                                                                   |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `projects`        | UUID identity, owner, nonblank trimmed name, calendar date and optional descriptive, workflow, organizational and technical fields. Identical names are allowed. Archiving changes a timestamp independently of status. |
| `notes`           | Dated Markdown. Most recent note date first, then creation time and UUID. The body keeps whitespace.                                                                                                                    |
| `prompt_versions` | Append only. Unique owner, project and version number. Restoring passes the exact old body into a new version.                                                                                                          |
| `links`           | Labeled HTTP(S) links. Only a conversation may be marked original. A partial unique index allows one original per project.                                                                                              |
| `repositories`    | Independent visibility, branch and one optional primary per project.                                                                                                                                                    |
| `releases`        | One deliverable per row. State, channel, visibility, dates, format, version and URL are independent. A same-project repository can supply the URL. Remove the reference before deleting a linked repository.            |
| `saved_filters`   | A checked JSON filter object with a case-insensitively unique name per owner. Both clients load it.                                                                                                                     |
| `write_receipts`  | Private retry metadata keyed by owner and request UUID. It holds a request fingerprint, record UUID and timestamp. Excluded from user exports.                                                                          |

Children reference the owner and project together. A release references all three of owner, project and repository. Deleting an Auth identity cascades through its workspace. **Recover the original user UUID.** Neither client offers permanent project deletion. The interfaces confirm child removal. Prompts cannot be updated or deleted by users.

Calendar values use PostgreSQL `date` and `YYYY-MM-DD` strings. Each client supplies its own local calendar day at capture. No calendar date is converted into a UTC instant for storage. Event times use `timestamptz` and are displayed locally. Lists of labels trim whitespace, drop empty entries and keep the first display spelling of each case-insensitive value. Custom kinds and channel names remain free text.

## Access and Sessions

- [Row-level security](https://supabase.com/docs/guides/database/postgres/row-level-security) covers all eight base tables. The authenticated policy requires `auth.uid() = owner_id` for existing and resulting rows, and rejects anonymous identities. The public surface has seven read-only `security_invoker` views. Direct writes to those views are denied. The authenticated role needs underlying grants for the invoker routines. Exposing `project_data` would bypass the API's conditional write protocol. See [securing the Data API](https://supabase.com/docs/guides/api/securing-your-api).
- Functions fix their search path, use the caller's privileges and restrict execution. Only authenticated sessions can use the seven public calls below. The local setup tools read the local administrative key in memory for fixture accounts. Neither application receives it. Both use a [publishable key](https://supabase.com/docs/guides/getting-started/api-keys).
- On web, `proxy.ts` passes refreshed cookies to the request and response. The dynamic page verifies claims again and rejects anonymous claims. The browser and both server clients use a cookie name scoped to Project OS and its Supabase origin, including the local port. This avoids replacing another local project's session. Hosted cookies require HTTPS. Only email and password login is supported. URL session detection is disabled.
- The response and API fetches disable shared caching. Query caches belong to a single mounted session. Cross-tab sign-out or a different owner closes the workspace. Local sign-out clears cookies and private state before navigation and attempts server revocation. See the [Next.js SSR guide](https://supabase.com/docs/guides/auth/server-side/nextjs).
- On Mac, the SDK uses Keychain storage scoped to bundle, purpose and endpoint, with an ephemeral URL session. Restore validates the signed-in user. Sign-out clears state and invalidates pending UI work. Folder associations stay scoped to the original account. Retain a stable signing identity for real use.
- The shared Xcode scheme uses distinct Debug, Testing and Release configurations. The Testing host uses local settings, skips automatic desktop session restoration and runs with its own bundle ID and sandbox. This keeps app-hosted tests independent of an open workspace.
- Both applications refresh after saves, on activation, reconnect and manual refresh. Drafts are in memory. Editors can keep a draft, warn on discard and offer a retry after failure. Save before closing the browser or quitting the app. Sign-out on one device is scoped to that local session. With no network, the server may be unable to revoke it. Previously issued access tokens can remain valid until expiry.

## Navigation and Reading

Home takes the most recent Draft, Planned or In Progress project in its recent results, falling back to the latest project. The remaining favorites and recent projects are deduplicated by UUID. The queue opens the selected release inside its project. Expanding the reading view retains the list and its selection.

Keyboard lookup searches active and archived projects separately. Longer searches, filters and explicit note and prompt searches belong to the library. On the web, history entries hold an opaque identifier. The mounted workspace keeps the last 64 sets of list criteria and page offsets in memory. Search text stays out of project URLs. Reloading a direct URL opens the authenticated project without relying on that history.

Both clients use the same status, priority and date semantics, with status text alongside the color and icon. Web typography uses locally served [Geist](../apps/web/public/licenses/geist.txt). The Mac uses the system font, SF Symbols, native toolbars and a split view.

A release search runs locally over title, project, format, version, state, channel and visibility. The queue never indexes release URLs. Local calendar comparisons apply to Planned and Ready records. The web stores queue and library filters in memory behind an opaque browser history identifier. Searches and draft text stay out of the address bar.

## Queries and Changes

| Data API function   | Behavior                                                                                                                                                                                                                              |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `search_projects`   | Case-insensitive literal substring search preserves `C++`, `C#`, `Next.js`, `.NET` and SQL wildcard characters. Deep search explicitly includes notes and prompt history. It returns one page with a total and stable UUID tie-break. |
| `project_detail`    | Owner-scoped project plus notes, ordered links, repositories, releases and prompt metadata. Clients request the selected body from `prompt_versions` by UUID on demand.                                                               |
| `workspace_options` | Counts, saved views and deduplicated autocomplete choices.                                                                                                                                                                            |
| `release_queue`     | Active projects' deliverables grouped by state, planned day with undated items last, then UUID. A release URL overrides a linked repository URL.                                                                                      |
| `export_workspace`  | One versioned JSON result with the owner's complete shared data in one read snapshot, including archived projects and prompt bodies.                                                                                                  |
| `write_record`      | The only public mutation. Validates entity, fields, operation, owner, parent and expected revision in one transaction.                                                                                                                |
| `write_confirmed`   | Checks the current owner's request and record UUIDs against a committed receipt. Returns only a boolean.                                                                                                                              |

Filter dimensions combine with AND. Values within a dimension combine with OR. Channel, state and release visibility must match the same deliverable. Any Live release counts as live. Only a Public Live release counts as publicly available. A public repository alone has no effect. The queue never publishes anything.

The search request uses a POST body. Lists default to 40 rows per page, with a server maximum of 200 per request. Search and export use JSON results to avoid silent truncation at the Data API row limit. A personal library is the target. Very large exports still depend on server memory and response limits. Store an encrypted database backup independently.

In web Settings, a private export requires confirmation. Cancel closes the dialog and aborts an in-flight request. Leaving Settings cancels it as well. A late response cannot start a download after sign-out. A file already downloaded remains on the device.

New records start at expected revision zero. Mutable changes carry the last observed revision. PostgreSQL checks the JSON field types, including list entries and exact calendar dates. An actual change increments the revision. An update that normalizes to the same stored values leaves both revision and activity untouched. Child writes lock the owner-scoped parent before changing a primary repository, original conversation or prompt sequence. A child edit updates project activity without invalidating an unrelated overview edit. Reads never update activity. Concurrent prompt appends compare against the last version under that lock.

A stale change returns `PT409`. A missing parent returns `PT404`. The editor keeps the draft, presents current values, and supports explicit reload or merging locally changed fields onto the new base. Review overlapping fields before saving. Each logical save uses one request UUID. A dropped response can be retried with identical input, returning the recorded UUID without a second mutation. Reusing that request UUID for different input is rejected. Failed transactions roll back the receipt.

If a refreshed child record or saved view is missing, an editor can explicitly create a separate draft with a new identity. Recovery never moves data to another parent. It clears a missing repository reference and yields to any replacement primary repository or original conversation. Retrying an unchanged draft uses its original request ID. If a user keeps editing after an interrupted creation, the clients check for the committed row and offer a merge. The last submitted values become the baseline for those subsequent edits. A confirmed prompt is immutable, so saving the follow-up version uses another UUID.

If an update reply is lost and the user keeps editing, a changed revision alone cannot identify who saved it. Before merging, both clients check the receipt. A confirmed update makes the submitted values the new comparison point. This preserves later server changes and deliberate reversions to the original values. An unconfirmed update keeps the original comparison point. An unavailable receipt check leaves the draft intact for retry.

## Private Text and Local Folders

A new prompt version closes the previous inline preview on Resume. An editor with a conflicting draft asks before loading the latest body for comparison. If that version is the editor's own interrupted save, the editor already has the text. Background refreshes only need prompt metadata.

Markdown rendering disables raw HTML, automatic image downloads and unsafe links. Opening an external link is an explicit action. Copy Prompt uses the stored string. Copy Handoff opens an editable snapshot with notes, prompt and private links off by default. Turning on notes includes the most recent entry by note date. Choose another entry or the whole history explicitly. Turning notes off resets that choice. A background refresh cannot change the reviewed selection. The preview masks common paths and credentials even with optional context selected. Shared [privacy examples](../contracts/privacy.json) cover link text, common bare domains, email addresses, nested destinations, query strings, private key blocks and credentials embedded in URLs. These checks are heuristic. Review the final text before copying. Both clients and a database trigger reject recognizable API keys. These checks are heuristic. Keep all credentials in a password manager. Inspect the preview, the system clipboard and every exported file as private data.

The web note reader uses GitHub-flavored Markdown. The Mac uses native attributed text with readable headings, lists, checkboxes, quotes and fenced code. It removes remote image attributes and preserves the description. Advanced styling such as Markdown tables may look different between the two clients. Editing always uses the stored source.

The native picker creates a read-only security-scoped bookmark. The app stores the opaque bytes in local defaults keyed by endpoint, owner and project. Resolution renews stale bookmarks and balances access with `defer`. Finder and VS Code use `NSWorkspace`. Unlink removes only the stored bookmark. There is no shell command, filesystem indexing, file upload or shared path field. A fresh installation without migrated app preferences starts unlinked.

## Change the Contract

1. Add a new ordered SQL file to `supabase/migrations`. Preserve existing data and compatibility with the previous clients. Review grants, policies, checks and the public view columns explicitly.
2. Run `pnpm db:migrate` against the development stack. Run `pnpm types`, then `pnpm types:check`. Review the generated diff.
3. [The generator](../scripts/generate.mjs) reads the migrated catalog, including underlying nullability and enum values, to produce [TypeScript](../apps/web/lib/database.ts) and [Swift Codable](../apps/macos/ProjectOS/Database.swift) models. This keeps a single mapping for the invoker views. The native app uses the pinned [2.55.9 SDK](https://github.com/supabase/supabase-swift/releases/tag/v2.55.9). Revisit [CLI type generation](https://supabase.com/docs/reference/cli/supabase-gen-types) when changing SDK generations.
4. Update JSON response models, editor field mappings, fixtures, SQL tests and both client suites together. Run the [verification workflow](VERIFICATION.md). Deployment and migrations remain separate manual operations.
