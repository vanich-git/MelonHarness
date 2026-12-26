# Security Policy

## Reporting a vulnerability

Please report security issues **privately** through GitHub's [Security Advisories](https://github.com/vanich-git/MelonHarness/security/advisories/new) (the **Report a vulnerability** button in the Security tab of this repository). Do not open a public issue for a vulnerability before it is fixed.

Please include:

- affected platform and app version,
- steps to reproduce,
- impact and any proof-of-concept details,
- whether the issue involves API keys, local files, command execution, the embedded browser or the updater.

## Scope

Melon Harness is a local desktop agent with significant local powers:

- the agent can read and edit files and run shell commands within the selected access mode (`readOnly`, `workspaceWrite`, `fullAccess`),
- the embedded browser can open local and remote pages,
- updates are downloaded from GitHub Releases and verified by size, SHA-256 and signature checks.

Please report issues such as:

- updater signature/hash or host-allowlist bypasses,
- escaping the workspace or access-mode restrictions,
- leaking API keys or account tokens in logs, diagnostics, crash output or backups,
- unsafe handling of imported bundles, skills or MCP/LSP configurations.

## Supported versions

Security fixes are made on the latest release published on GitHub Releases. Please test against the latest version before reporting.

## Handling secrets

- API keys are stored in Keychain on macOS and in a `0600` secrets file on Linux.
- Diagnostics and backup files can contain sensitive configuration; review them before sharing publicly.
- Never paste API keys, tokens or private project contents into public issues.
