# Installation and updates

Use an administrator-managed checkout or extracted release. Preserve the complete tree, including `DevTools.Files.psd1`, the helper files, and `agent-env`. Run the setup entry point from that directory in an administrator PowerShell session. Use standard sessions for project code and post-install verification.

| Goal | Command |
|---|---|
| Open the selector | `.\Install-DevTools.ps1` |
| Foundation only | `.\Install-DevTools.ps1 -Components @()` |
| Foundation and agent venv | `.\Install-DevTools.ps1 -Components AgentEnv` |
| Add document tools | `.\Install-DevTools.ps1 -Components Documents` |
| Install default selection without a window | `.\Install-DevTools.ps1 -NonInteractive` |

Choose the [cache mode](configuration.md) on the first run. Build Tools are opt-in. Unchecked families stay installed. Rerun from the checkout to refresh `C:\DevTools\setup` after a repository update.

Sign out and back in. For each account, run `C:\DevTools\setup\Test-DevTools.ps1` without elevation. It can create temporary projects and use the network. For a passive check use [inventory](troubleshooting.md). Confirm removed or stale commands in a fresh shell before changing PATH.

[Return to the setup guide](../README.md)
