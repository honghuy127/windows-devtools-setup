# Test guide

Run `.\tests\Run-Offline.ps1 -ReportDirectory $env:TEMP\devtools-checks` from each supported PowerShell version with Git and Python on PATH. The runner launches each suite in a separate process. Without `-ReportDirectory` it only prints results. Do not run alongside active maintenance because the lock test uses the actual mutex.

| Suite | Focus |
|---|---|
| Regression | Simulated installers and Windows adapters, Git fixture, exit codes, ownership and recovery |
| Contracts | Copied module API, component choices, localized WinGet text, malformed records, Unicode paths, inventory, task results and temporary app-data backups |
| ProcessLifecycle | Cross-process locking, interrupted checkpoints, conflict handling and retry |

CI retains `offline-checks` for seven days. The version-specific JSON files include completed check names, suite exit codes and timings. A failing suite can stop at its first failed assertion. Use the job log for the failure message. `analyzer.json` groups findings by rule and severity. Errors fail CI and warnings above the recorded baseline trigger a warning.

Use the manual [lifecycle workflow](../.github/workflows/windows-lifecycle.yml) on main for disposable Windows Server testing. It checks private, restricted and shared configurations. See [hosted test coverage](../README.md#testing-the-lifecycle) for exclusions. Desktop sign-in, client Windows, ARM64 and real multi-user testing require separate machines.

[Return to the setup guide](../README.md)
