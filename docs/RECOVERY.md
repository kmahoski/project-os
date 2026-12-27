# Recover an empty workspace

Use a version 1 JSON file from **Settings → Export JSON** on the web. You can restore it from the web or Mac app. Export includes private links, notes, archived projects and every prompt version. Keep the file private. A JSON export leaves out sign-in credentials, sessions, write receipts and Mac folder bookmarks.

## Before you start

- Apply pending migrations through [009](../supabase/migrations/20261227000900_workspace_recovery.sql) to the destination. See [local setup](SETUP.md) or [production operations](PRODUCTION.md). A web build leaves the database unchanged.
- Sign in to the account that should own the restored records. Recovery accepts a single account’s export, up to 8 MiB. Use only a file you trust and have permission to restore.
- Check that the destination has no active or archived projects and no saved views. If it contains work, leave it intact and use a separate empty workspace. Close competing editors and save any drafts you need before switching accounts.
- For a complete environment recovery including sign-in identities, larger data sets or existing record URLs, follow [the database recovery procedure](PRODUCTION.md). A portable import assigns new record IDs.

## Review and restore

1. In **Settings**, choose **Import JSON**. Check the destination email. Select the file using **Workspace export** on the web or **Choose File** on the Mac.
2. Select **Preview Import**. After checking the format, size and likely credentials on this device, the app sends the full file, including private text, to the connected database for validation. The preview writes no records. The summary shows when the file was exported and counts for projects, archived projects, notes, prompt versions, links, repositories, releases and saved views. The archived count is part of the project total.
3. If anything looks wrong, cancel. To continue, choose **Restore Workspace**. This action has no undo. It checks the account, file and empty destination again, then imports all the records together.
4. Confirm the project and archive counts. Open a saved view, check a release linked to a repository, and compare a prompt version you know. Link folders again on each Mac, and update any bookmarks to old project URLs.

## If something goes wrong

- **Invalid export.** Choose the original file again. Unsupported versions, duplicate keys, mixed owners, broken references, invalid dates, skipped prompt versions and possible credentials are rejected. Keep credentials out of project content. Never post an export in a support ticket.
- **The destination changed.** Refresh the workspace and check the account. A project or saved view added during review prevents the import. The import never merges with or clears existing work.
- **No confirmation.** Use **Retry Recovery** in the same dialog. A repeated request confirms a completed import without adding another copy. If you already closed the dialog, refresh before trying again.
- **Missing database update.** Apply migration 009 to the correct destination, then reopen Settings.

The database preserves the original calendar dates, timestamps, revisions, prompt text and version order. It assigns ownership to the signed-in destination and reconnects child records to their new projects. A release that referred to a repository still points to the corresponding restored repository. Links and text that contain an old project URL are kept verbatim.
