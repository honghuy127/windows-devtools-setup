# Recovering a maintenance run

Read `C:\DevTools\.operation.json` and the preceding `.operation.previous.json` locally. Operation options may contain account names and paths. Use the [health report](troubleshooting.md) when sharing a summary.

| Result | Action |
|---|---|
| Running | Check whether setup is still active. Wait for an active operation. If the previous process exited, repeat its exact command. |
| RecoveryRequired | Resolve the reported cause, then repeat the same selection and settings. |
| Partial | Check failed families and retry their installation. |
| Completed | Verify the account after any requested restart and sign-in. |

Exit codes are 0 for completion, 1 for a terminating error, 2 for incomplete optional installations, 3 for recovery or a conflicting plan, and 3010 for a verified installation requesting restart.

A retry rechecks installed versions and skips completed removal families. The same removal ID prevents duplicate per-user work. An interrupted vendor installer may require separate repair. A failed tracked setting write is reversed only when its current value still matches the attempted write.

If a different plan is necessary, verify that no operation is active and review the machine state before archiving the current report. Archiving does not reverse changes. Preserve marker and settings backups and avoid hand-editing ownership or completion records.

[Return to the setup guide](../README.md)
