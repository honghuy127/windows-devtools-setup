#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Object','Table','Json')][string]$Format = 'Table')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DevTools-Catalog.ps1')
. (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')
. (Join-Path $PSScriptRoot 'Winget-Helpers.ps1')
Assert-DevToolsRoot
$state = Get-Content -LiteralPath (Join-Path $DevToolsRoot '.devtools-managed') -Encoding UTF8 -Raw | ConvertFrom-Json
$winget = (Get-Command winget.exe -ErrorAction Stop).Source
$rows = @(Get-DevToolsPackages $DevToolsWinget $DevToolsBuildToolsId $state {
    param($packageId, $missing)
    Get-WingetInstalledVersion $winget $packageId $missing
})
switch ($Format) {
    Object { $rows }
    Table { $rows | Sort-Object Family,Id | Format-Table -AutoSize }
    Json { ConvertTo-Json -InputObject $rows }
}
