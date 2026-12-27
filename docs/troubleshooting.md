# Reading the health report

Run `.\Get-DevToolsInventory.ps1 -Scope Health` without elevation. This reads the installed marker, checks file presence, lists Python distributions from `.dist-info` names and compares selected machine and process variables. It does not launch Python, WinGet or desktop applications. The recorded version is the last recorded value. Use `Test-DevTools.ps1` for runtime verification.

| Status | Meaning and next step |
|---|---|
| MachineDrift | The machine setting differs from the expected configuration. Check for intentional administrator changes before rerunning setup. |
| SessionDrift | Machine configuration matches. Restart the terminal or agent, sign out and in, and check for a user override. |
| Missing / Incomplete | Inspect the named component and operation report before retrying that family. |
| Member / NonMember | The current token includes or lacks the writers SID. Membership alone does not prove effective filesystem access. |
| Requested / Provisioned | Desktop status from the kit. Check current-user registration separately after sign-in. |
| Pending / OtherProfiles | The current account has queued work, or the record applies to different profiles. |
| Absent | An optional record or component is absent. Older installations can lack operation and settings journals. |
| Unreadable / Unverified | A record, path or check could not be evaluated. Preserve the original files and check permissions and schema. |

`-IncludeCacheSize` sums logical bytes under managed shared folders. It skips linked descendants, counts hard links by directory entry, and can be slow. Private user caches are outside this scan.

`-Scope Packages` is the default WinGet query. `-Scope All -Format Json` returns separate `Health` and `Packages` arrays. The health rows have `Area`, `Name`, `Status` and `Detail` fields. Raw setting values, user SIDs and operation signatures are omitted. Reports still identify installed software and versions. Review them before sharing.

[Return to the setup guide](../README.md)
