# Roadmap

Project OS is designed for one person returning to many projects. Priorities favor quicker resumption and dependable cross-device editing.

## 0.6.0 source release

[Preview and recover an exported workspace](docs/RECOVERY.md) in web or Mac Settings. You can check the record counts before restoring into an empty account. This release also improves editing, keyboard navigation and first use on slow connections.

Apply migrations through 009 before updating either client. See the [changelog](CHANGELOG.md) for upgrade details.

## 0.7.0 focus · usability and accessibility

- Follow a project across several sessions. Resume a draft, find older work, resolve an edit and prepare a handoff. Verify that keyboard focus stays with the task.
- Review navigation, announcements, date controls and sheets in compact and wide layouts. Include a live VoiceOver pass alongside automated checks.
- Check search, saved filters, keyboard paging and recovery with a representative library.

## Further release checks

Use the [release checklist](docs/RELEASE.md) to record findings privately.

- Restore a fictional workspace on a second installation. Confirm that a populated destination is protected and that folder links stay local to each Mac.
- Verify setup on two physical Macs and test both Intel and Apple silicon.
- Before distributing a Mac application, verify Developer ID signing, notarization, Gatekeeper and a clean installation from the delivery package.

## Under Consideration

- Optional templates for repeated project setups.
- A signed and notarized Mac build after installation and recovery have been verified on additional machines.

## Scope

A release in Project OS records what happened elsewhere. The app does not submit content, deploy software or post to a platform. External AI calls, automatic filesystem indexing, billing and team administration are outside the current scope.

Use [the issue forms](https://github.com/kmahoski/project-os/issues/new/choose) to describe a workflow with fictional examples. These items are proposals without delivery dates.
