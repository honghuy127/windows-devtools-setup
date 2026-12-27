#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Object','Table','Json')][string]$Format = 'Table',
    [ValidateSet('Packages','Health','All')][string]$Scope = 'Packages',
    [switch]$IncludeCacheSize
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DevTools-Catalog.ps1')
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1')
Assert-DevToolsRoot
$state = Get-Content -LiteralPath (Join-Path $DevToolsRoot '.devtools-managed') -Encoding UTF8 -Raw | ConvertFrom-Json
if ($Scope -eq 'Packages' -and $IncludeCacheSize) { throw 'Use -Scope Health or All with -IncludeCacheSize.' }
if ($Scope -ne 'Health') {
    $winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
    if (!$winget -and $Scope -eq 'Packages') { throw 'WinGet is unavailable. Use -Scope Health for offline checks.' }
    $rows = @(Get-DevToolsPackages $DevToolsWinget $DevToolsBuildToolsId $state {
        param($packageId, $missing)
        if ($winget) { Get-WingetInstalledVersion $winget $packageId $missing }
    })
}
if ($Scope -ne 'Packages') {
    $health = @(Get-DevToolsHealth $DevToolsRoot $state -IncludeCacheSize:$IncludeCacheSize)
}
if ($Format -eq 'Table') {
    if ($Scope -ne 'Packages') { $health | Sort-Object Area,Name | Format-Table -AutoSize }
    if ($Scope -ne 'Health') { $rows | Sort-Object Family,Id | Format-Table -AutoSize }
    return
}
if ($Scope -eq 'All') { $result = [pscustomobject]@{ Health = $health; Packages = $rows } }
elseif ($Scope -eq 'Health') { $result = $health }
else { $result = $rows }
if ($Format -eq 'Json') { ConvertTo-Json -InputObject $result -Depth 6 }
else { $result }
