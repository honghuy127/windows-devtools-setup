# Ownership migration

Use `.\Get-DevToolsInventory.ps1` to review exact machine WinGet IDs. `Managed` means the kit observed a new installation. `Adopted` means an administrator accepted ownership. `PreExisting` and `Unknown` packages are kept by default. Treat `Unverified` as missing evidence and retry the query before deciding.

1. Check that no earlier operation needs [recovery](recovery.md).
2. Preview reconciliation with `.\Update-DevToolsInventory.ps1 -WhatIf` in an administrator session.
3. If needed, preview explicit adoption with `.\Update-DevToolsInventory.ps1 -AdoptPackages Git.Git -WhatIf`. Confirm the package is installed and should be removed with its family.
4. Apply the reviewed command without `-WhatIf` and repeat the inventory.

Reconciliation removes ownership for confirmed missing packages. The initial migration retains `.devtools-managed.before-v3`. Inventory writes retain the preceding marker at `.devtools-managed.before-inventory`. A marker backup contains metadata and cannot recover applications or old settings. Never infer ownership from a family name alone.

[Return to the setup guide](../README.md)
