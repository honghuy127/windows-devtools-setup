# Removal

Close affected apps and preview the exact selection as administrator. For example, `.\Uninstall-DevTools.ps1 -Components Documents -WhatIf` previews document-tool removal. Review [ownership](migration.md) first. The family preview does not enumerate every personal file.

- Keep the default to preserve pre-existing and unknown WinGet packages. `-RemovePreExistingPackages` expands removal to all catalog IDs in selected machine WinGet families.
- Include `AgentEnv` when removing `SharedCore` if the venv is present. The shared cache, models and installed setup kit remain.
- Use `-SettingsFor` for specific selected families or `-RemoveSettings` for all applicable selections. This can delete personal configuration. See the [file list](../README.md#keep-or-remove-settings).
- Use `-DeferUserRemoval` to queue account-specific work until sign-in. Otherwise the kit also attempts the console account immediately.

When retaining settings, inspect `%LOCALAPPDATA%\DevTools\UninstallBackups` before manually restoring app data. A failed backup delays removal. Close the app and retry `Uninstall-UserTools.ps1` as that account without elevation. Check `%LOCALAPPDATA%\DevTools\uninstall.log`.

## Command-line tools

Select `CodexCLI` or `ClaudeCLI` individually. **Select managed tools** skips both. Check the account name in the preview, especially if you used another account for elevation. Close CLI processes before continuing. The helper runs without elevation in the matching console account or at its next sign-in.

- `CodexCLI` removes recognized stable releases under `%USERPROFILE%\.codex\packages\standalone\releases` and the matching current and launcher junctions. It preserves other Codex packages, including the app-server daemon.
- `ClaudeCLI` removes Claude Code binaries at `%USERPROFILE%\.local\bin\claude.exe` and numbered versions under `%USERPROFILE%\.local\share\claude\versions`.
- Both also check the default per-user npm prefix `%APPDATA%\npm` for the matching package (`@openai/codex` or `@anthropic-ai/claude-code`). Finish npm removals before removing Node.js.

Personal settings, desktop apps, PATH entries and empty installation directories are retained. Custom paths, other package managers and WSL are outside this scope. Check `%LOCALAPPDATA%\DevTools\uninstall.log` for results.

[Return to the setup guide](../README.md)
