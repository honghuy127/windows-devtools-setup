#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
Installs or updates the shared Windows development environment. The default checkbox window selects
all optional families except BuildTools. The shared uv/Python foundation is maintained on every run.

Setup-DevTools.ps1 handles the foundation and selected winget tools. The other installation scripts
handle the shared agent venv, agent instructions and desktop apps when selected. Up-to-date components
are reused. Previously installed families remain installed when skipped.

Run as administrator from a clone or extracted kit. Setup refreshes C:\DevTools\setup.
Use -NonInteractive for the default unattended selection or -Components for explicit families.
With -Interactive, the selection options preselect the checkboxes. Existing cache configuration is
reused on reruns. See README.md for the available families, settings and uninstall instructions.

Examples
  .\Install-DevTools.ps1
  .\Install-DevTools.ps1 -NonInteractive
  .\Install-DevTools.ps1 -Components AntigravityApp,AntigravityCLI
  .\Install-DevTools.ps1 -Writers Members -WriterMembers alice,bob
#>
[CmdletBinding()]
param(
    [switch]$Interactive,
    [switch]$NonInteractive,
    [ValidateSet('Development', 'Documents', 'AgentEnv', 'AgentInstructions', 'Claude', 'Codex', 'AntigravityCLI', 'AntigravityApp', 'BuildTools')]
    [AllowEmptyCollection()][string[]]$Components,
    [switch]$PrivateCaches,     # no shared caches (per-user caches; only Python is shared)
    [switch]$NoDeveloperMode,   # don't enable Developer Mode (Hugging Face can't use symlinks)
    [switch]$SkipAgentEnv,
    [switch]$SkipAgentInstructions,
    [switch]$SkipDesktopApps,
    # --- passed through to Setup-DevTools.ps1 (see the descriptions there) ---
    [ValidateSet('AllUsers', 'Members')][string]$Writers,
    [string[]]$WriterMembers,
    [string]$WritersGroup,
    [string[]]$SharedRepoRoots,
    [ValidateSet('', 'true', 'false', 'input')][string]$GitAutoCrlf,
    [switch]$SkipExtras,
    [switch]$InstallBuildTools
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DevTools-Catalog.ps1')
# Reload the selector when this PowerShell session predates a kit update.
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1') -Force
$componentLabels = $DevToolsComponentLabels
$selected = @(Get-DevToolsSelection $componentLabels $PSBoundParameters)

if ($Interactive -and $NonInteractive) { throw 'Choose either -Interactive or -NonInteractive.' }
# Explicit component lists remain convenient for unattended installs; -Interactive can preview them.
$showSelector = if ($PSBoundParameters.ContainsKey('Interactive')) { [bool]$Interactive }
    else { !$NonInteractive -and !$PSBoundParameters.ContainsKey('Components') }
if ($showSelector) {
    $choice = Select-DevToolsComponents $componentLabels $selected
    if (!$choice.Accepted) { Write-Host 'Installation cancelled.'; return }
    $selected = $choice.Components
}

$wrapperOnly = @('Interactive', 'NonInteractive', 'Components', 'PrivateCaches', 'NoDeveloperMode', 'SkipAgentEnv', 'SkipAgentInstructions', 'SkipDesktopApps', 'SkipExtras', 'InstallBuildTools')
$setupParams = @{}
foreach ($k in $PSBoundParameters.Keys) { if ($wrapperOnly -notcontains $k) { $setupParams[$k] = $PSBoundParameters[$k] } }
$maintenanceLock = Enter-DevToolsLock
$run = @{ Components = @($selected) + 'SharedCore'; Operation = $null }
try {
$existingMarker = 'C:\DevTools\.devtools-managed'
$existing = if (Test-Path -LiteralPath $existingMarker) { Read-DevToolsState $existingMarker Marker }
if ($existing -and !$PSBoundParameters.ContainsKey('PrivateCaches')) { $setupParams['ShareCaches'] = [bool]$existing.ShareCaches }
elseif (!$PrivateCaches) { $setupParams['ShareCaches'] = $true }
if ($existing.ShareCaches) {
    if (!$setupParams.ContainsKey('Writers') -and $existing.WritersMode) { $setupParams['Writers'] = $existing.WritersMode }
    if (!$setupParams.ContainsKey('WritersGroup') -and $existing.WritersGroup) { $setupParams['WritersGroup'] = $existing.WritersGroup }
}
if (!$NoDeveloperMode) { $setupParams['EnableDeveloperMode'] = $true }
$setupParams['ToolFamilies'] = @($selected | Where-Object { $_ -in @('Development', 'Documents', 'AntigravityCLI') })
$setupParams['InstallBuildTools'] = $selected -contains 'BuildTools'
Write-Host ('Selected optional components: ' + $(if ($selected.Count) { $selected -join ', ' } else { '(none)' }))

$run.Options = [ordered]@{
    Shared = [bool]$setupParams.ShareCaches
    DeveloperMode = !$NoDeveloperMode
    Writers = $(if ($setupParams.Writers) { $setupParams.Writers } else { 'AllUsers' })
    Group = $(if ($setupParams.WritersGroup) { $setupParams.WritersGroup } else { 'DevTools Writers' })
    Members = @($WriterMembers | Where-Object { $_ } | Sort-Object)
    Git = $GitAutoCrlf
    Repos = @($SharedRepoRoots | Where-Object { $_ } | Sort-Object)
}
if ($existing) {
    Assert-DevToolsRoot
    $run.Operation = Start-DevToolsOperation $DevToolsRoot Install $run.Components $run.Options
    if (!$run.Operation) { exit 3 }
}
$setupParams['RunContext'] = $run
$issues = [Collections.Generic.List[string]]::new()
$setupParams['Failures'] = $issues
& (Join-Path $PSScriptRoot 'Setup-DevTools.ps1') @setupParams
$kit = 'C:\DevTools\setup'   # Setup copied the kit here if it was run from elsewhere
if ($selected -contains 'AgentEnv') {
    Save-DevToolsOperation $DevToolsRoot $run.Operation AgentEnv
    & (Join-Path $kit 'Install-AgentEnv.ps1') }
if ($selected -contains 'AgentInstructions') {
    Save-DevToolsOperation $DevToolsRoot $run.Operation AgentInstructions
    & (Join-Path $kit 'Install-AgentInstructions.ps1') }
$desktopFamilies = @($selected | Where-Object { $_ -in @('Claude', 'Codex', 'AntigravityApp') })
if ($desktopFamilies.Count) {
    Save-DevToolsOperation $DevToolsRoot $run.Operation Desktop
    & (Join-Path $kit 'Install-DesktopApps.ps1') -DesktopFamilies $desktopFamilies -Failures $issues }
if ($issues.Count) {
    Save-DevToolsOperation $DevToolsRoot $run.Operation Finish Partial $issues
    Write-Warning ('Incomplete installation: ' + ($issues -join ', '))
    exit 2
}
Write-Host ''
Write-Host 'Setup run finished. Review any warnings. Every user: sign out/in, then run (non-elevated):  C:\DevTools\setup\Test-DevTools.ps1'

Save-DevToolsOperation $DevToolsRoot $run.Operation Finish Completed
if ($run.Operation.Restart) { exit 3010 }
} catch {
    if ($run.Operation) {
        Save-DevToolsOperation $DevToolsRoot $run.Operation $run.Operation.Step RecoveryRequired @($_.Exception.GetType().Name)
    }
    throw
} finally { Exit-DevToolsLock $maintenanceLock }
