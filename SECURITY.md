# Security

## Reporting a security issue

Please report vulnerabilities privately using [GitHub's vulnerability reporting form](https://github.com/honghuy127/windows-devtools-setup/security/advisories/new). Include the affected script, Windows version, relevant configuration and steps to reproduce. Redact account credentials, API keys and other personal data from logs.

## How the kit is managed

- The main installation and uninstall scripts run with administrator privileges. They manage machine-wide software, PATH and shared-environment configuration. Normal development work and agent commands run without elevation.
- The kit installs tools and stores its managed state under `C:\DevTools`. Its trusted directories (including `bin`, the Python interpreter, the agent venv and the setup kit) are administrator/SYSTEM writable. Regular users receive read and execute access.
- Setup validates ownership of an existing managed root and rejects unsafe linked directories before adopting or operating on it. The uninstaller also checks the managed root before changing it and checks the boundaries of paths it removes.
- User-scoped Antigravity installation and per-user uninstallation run with the signed-in user's limited interactive token. Pending removals are stored in the administrator-managed DevTools directory and apply only to the user profiles recorded in the removal request.

## Download and update policy

- Setup resolves the latest stable uv release and verifies its archive using the release's SHA-256 digest or checksum. WinGet verifies Antigravity App downloads against its installer manifest. Cached installers are checked against a known verified hash before reuse. Tesseract language data is verified against SHA-256 hashes from fixed repository revisions.
- Machine-wide WinGet packages and optional Visual Studio Build Tools are resolved to the latest catalog versions at run time. WinGet verifies installer hashes. Packages already installed at the latest version or newer are left in place.
- The Python environment is synchronized from `agent-env/uv.lock`, which records resolved versions and hashes. Elevated uv operations use a separate administrator-owned cache. The shared agent venv is built using copies to keep its installed packages independent of writable user caches.
- CI publishes the full resolved Python dependency graph from the validated lockfile on `main`, so Dependabot can track the versions installed by the kit.
- Claude and Codex use the latest available WinGet MSIX version. Setup verifies downloads through WinGet and checks MSIX signatures and package identity before provisioning. The provisioned version is checked before a new package is downloaded.
- Codex's per-user runtime check examines generated executable paths. Repair opens the registered desktop application so it can refresh its own runtime configuration and apply its existing permission settings.

## Open dependency advisories

Pillow versions through 13.0.0 have an integer overflow in ImageMath division and modulo ([CVE-2026-137940](https://github.com/advisories/GHSA-rr9w-vmjp-9cg9)). The upstream fix is merged, but as of December 26, 2026, a fixed stable release has yet to be published. Until the shared Python environment is updated to a patched release, avoid these ImageMath operations on untrusted signed 32-bit (`I` mode) images. Dependabot security updates are enabled for the Python lockfile.

## Shared cache permissions

The shared caches are a deliberate exception to the read-only toolchain. With the default `AllUsers` setting, every authenticated account can write to `C:\DevTools\cache` and `C:\DevTools\models`, including agent sandbox accounts. A writer can alter cached files or downloaded models that another account may later use.

Use `-Writers Members -WriterMembers <accounts>` to limit cache writers to trusted accounts, or select `-PrivateCaches` on the first installation to use individual caches. Reusing caches across accounts assumes that the accounts with write access trust one another.

## Uninstallation and personal data

The interactive uninstaller starts with nothing selected and keeps personal settings unless their removal is explicitly selected. Machine-wide packages are uninstalled by exact ID. The per-user helper performs app removal and settings cleanup in each user's session.

For Claude and Codex, the settings-retention option backs up the file-based MSIX app data before calling the native uninstaller. If the backup fails, removal is deferred. Antigravity roaming app data is also backed up when retaining settings. Backups are stored under the affected user's `%LOCALAPPDATA%\DevTools\UninstallBackups` for manual restoration. They can contain personal app data and should be treated accordingly.

The uninstall tool retains shared cache and model directories, project files and project environments. Selecting settings cleanup removes the documented configuration files for the chosen families. Selecting clean MSIX removal allows Windows to remove the app's container, including its local state. User-level failures can be retried at the next sign-in or from the affected account.

Use `-WhatIf` to review a removal from an administrator PowerShell before applying it. See the [README](README.md#uninstall-tools) for the available choices.
