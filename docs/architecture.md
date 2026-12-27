# Architecture

`Install-DevTools.ps1` resolves the selection, opens a maintenance operation and calls `Setup-DevTools.ps1`. Setup refreshes the kit, installs the shared foundation and handles selected WinGet families. The wrapper then calls the agent, instruction and desktop installers from the installed kit.

## Shared module

`DevTools.State.psm1` loads the files listed in `DevTools.Files.psd1` into one PowerShell module. Its function list defines the public API. Setup, removal and the offline test fixture use `Get-DevToolsModuleFiles` to copy the same dependencies. Keep helpers free of installation side effects at import time.

| Source | Responsibility |
|---|---|
| DevTools.Selection.ps1 | Component defaults, filters and interactive selectors |
| DevTools.Environment.ps1 | Checked command execution, environment variables and PATH |
| DevTools.Python.ps1 | Interpreter, venv and browser cache probes |
| Winget-Helpers.ps1 | WinGet output parsing, version comparison and package verification |
| DevTools.Desktop.ps1 | MSIX identity, provisioned package selection and app-data backup |
| DevTools-Removal.ps1 | Removal paths, profile queue and interactive tasks |
| DevTools.Lifecycle.ps1 | Locking, operation records and ownership migration |
| DevTools.Settings.ps1 | Typed registry values, Git, PATH positions and group membership |
| DevTools.Validation.ps1 | State file shape and version checks |
| DevTools.Diagnostics.ps1 | Passive, current-account inventory |

## State boundaries

The machine marker records selected capabilities and ownership. The settings journal records reversible changes. The operation journal records progress. Desktop provisioning and per-user cleanup have separate files. A successful machine step can still require sign-in. The user helper records completion per family under `HKCU\Software\DevTools\UserUninstall`. See [recovery](recovery.md) for interrupted operations.

[Return to the setup guide](../README.md)
