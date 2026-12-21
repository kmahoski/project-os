# Security Policy

## Report a Problem Privately

Use [Report a vulnerability](https://github.com/kmahoski/project-os/security/advisories/new) to contact the maintainer privately. Keep sensitive details out of public issues, discussions and pull requests.

Describe the affected version, client and expected behavior. Include a minimal reproduction with fictional records if possible. Remove credentials, cookies, local paths, private URLs and identifying text. Never attach a database dump, a workspace export, a browser trace or a Keychain item.

Please test only with accounts and local services you control. If you discover a problem involving someone else's records, stop and report the minimum necessary information.

## Supported Versions

During the 0.x series, fixes target the latest tagged release. Each installation is managed by its owner. Review migrations, back up the database and follow the [operations guide](docs/PRODUCTION.md) when updating.

## Deployment Checklist

- Use a separate Supabase project for each environment. Restrict signup, disable anonymous access and expose only the intended API schema.
- Give the clients only the project URL and publishable key. Store administrator credentials separately. Keep row-level security and all ownership checks enabled.
- Deploy from trusted branches. Never pass live credentials to pull requests or local test fixtures.
- Treat exports and clipboard content as private. Read the handoff preview each time. Automated credential detection has limits.
- If a credential was accidentally shared, revoke or rotate it at the provider and review recent access. Removing it from a file cannot undo exposure.
