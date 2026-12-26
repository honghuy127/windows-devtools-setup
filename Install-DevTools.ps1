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
$componentLabels = $DevToolsComponentLabels

function Select-Components([System.Collections.IDictionary]$Labels, [string[]]$Selected) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'DevTools Setup'
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.AutoScaleMode = 'Font'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $form.ClientSize = New-Object System.Drawing.Size(680, 430)

    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'
    $layout.Padding = New-Object System.Windows.Forms.Padding(18)
    $layout.ColumnCount = 1
    $layout.RowCount = 4
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    $form.Controls.Add($layout)

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'Choose tool families to install or update'
    $title.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    $title.AutoSize = $true
    $layout.Controls.Add($title, 0, 0)

    $description = New-Object System.Windows.Forms.Label
    $description.Text = "Shared uv/Python and cache configuration are always maintained.`r`nClearing a checkbox skips that family for this run."
    $description.AutoSize = $true
    $description.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 12)
    $layout.Controls.Add($description, 0, 1)

    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.Dock = 'Fill'
    $list.CheckOnClick = $true
    $list.HorizontalScrollbar = $true
    $list.IntegralHeight = $false
    $keys = @($Labels.Keys)
    foreach ($key in $keys) { [void]$list.Items.Add($Labels[$key], ($Selected -contains $key)) }
    $layout.Controls.Add($list, 0, 2)

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.Dock = 'Fill'
    $buttons.FlowDirection = 'RightToLeft'
    $buttons.WrapContents = $false
    $buttons.Padding = New-Object System.Windows.Forms.Padding(0, 10, 0, 0)
    $layout.Controls.Add($buttons, 0, 3)
    $install = New-Object System.Windows.Forms.Button
    $install.Text = 'Install selected'
    $install.AutoSize = $true
    $install.DialogResult = 'OK'
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.AutoSize = $true
    $cancel.DialogResult = 'Cancel'
    $all = New-Object System.Windows.Forms.Button
    $all.Text = 'Select all'
    $all.AutoSize = $true
    $all.Add_Click({ for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $true) } })
    $none = New-Object System.Windows.Forms.Button
    $none.Text = 'Clear all'
    $none.AutoSize = $true
    $none.Add_Click({ for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $false) } })
    $buttons.Controls.AddRange(@($install, $cancel, $none, $all))
    $form.AcceptButton = $install
    $form.CancelButton = $cancel

    try {
        if ($form.ShowDialog() -ne 'OK') { return [pscustomobject]@{ Accepted = $false; Components = @() } }
        $chosen = @($list.CheckedIndices | ForEach-Object { $keys[$_] })
        [pscustomobject]@{ Accepted = $true; Components = $chosen }
    } finally { $form.Dispose() }
}

if ($PSBoundParameters.ContainsKey('Components')) { $selected = @($Components) }
else { $selected = @($componentLabels.Keys | Where-Object { $_ -ne 'BuildTools' }) }
if ($InstallBuildTools -and $selected -notcontains 'BuildTools') { $selected += 'BuildTools' }
if ($SkipExtras) { $selected = @($selected | Where-Object { $_ -notin @('Development', 'Documents', 'AntigravityCLI') }) }
if ($SkipAgentEnv) { $selected = @($selected | Where-Object { $_ -ne 'AgentEnv' }) }
if ($SkipAgentInstructions) { $selected = @($selected | Where-Object { $_ -ne 'AgentInstructions' }) }
if ($SkipDesktopApps) { $selected = @($selected | Where-Object { $_ -notin @('Claude', 'Codex', 'AntigravityApp') }) }
if ($Interactive -and $NonInteractive) { throw 'Choose either -Interactive or -NonInteractive.' }
# Explicit component lists remain convenient for unattended installs; -Interactive can preview them.
$showSelector = if ($PSBoundParameters.ContainsKey('Interactive')) { [bool]$Interactive }
    else { !$NonInteractive -and !$PSBoundParameters.ContainsKey('Components') }
if ($showSelector) {
    $choice = Select-Components $componentLabels $selected
    if (!$choice.Accepted) { Write-Host 'Installation cancelled.'; return }
    $selected = $choice.Components
}

$wrapperOnly = @('Interactive', 'NonInteractive', 'Components', 'PrivateCaches', 'NoDeveloperMode', 'SkipAgentEnv', 'SkipAgentInstructions', 'SkipDesktopApps', 'SkipExtras', 'InstallBuildTools')
$setupParams = @{}
foreach ($k in $PSBoundParameters.Keys) { if ($wrapperOnly -notcontains $k) { $setupParams[$k] = $PSBoundParameters[$k] } }
. (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')
$maintenanceLock = Enter-DevToolsLock
$run = @{ Components = @($selected) + 'SharedCore'; Operation = $null }
try {
$existingMarker = 'C:\DevTools\.devtools-managed'
$existing = if (Test-Path -LiteralPath $existingMarker) { Get-Content -LiteralPath $existingMarker -Raw -Encoding UTF8 | ConvertFrom-Json }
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
