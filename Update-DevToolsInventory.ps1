#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess)]
param([string[]]$AdoptPackages = @())
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1')
$lock = Enter-DevToolsLock
try {
    Assert-DevToolsRoot
    $marker = Join-Path $DevToolsRoot '.devtools-managed'
    $state = Read-DevToolsState $marker Marker
    $rows = @(& (Join-Path $PSScriptRoot 'Get-DevToolsInventory.ps1') -Format Object)
    $rows | Format-Table -AutoSize
    $old = $state | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    Update-DevToolsOwnership $state $rows $AdoptPackages
    if ($PSCmdlet.ShouldProcess($marker, "Reconcile missing packages and adopt [$($AdoptPackages -join ', ')]")) {
        Backup-DevToolsMarker $marker $old
        [IO.File]::Copy($marker, "$marker.before-inventory", $true)
        Write-DevToolsState $marker $state
    }
} finally { Exit-DevToolsLock $lock }
