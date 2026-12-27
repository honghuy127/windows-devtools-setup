#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
Removes selected machine-wide tool families and schedules the selected per-user app/settings removals.
The interactive selector starts with nothing checked. Settings are retained unless explicitly selected.
Use -Components for an explicit command-line selection. -RemoveSettings cleans all supported selected
families, while -SettingsFor selects individual families. -WhatIf previews the removal.
-DeferUserRemoval queues user work for sign-in without starting a console task.
Remove the shared agent environment before or together with SharedCore. Shared cache/model directories,
project files and the setup kit are retained. User app removals finish in each account's own session.
The user helper preserves file-based MSIX data in a local backup when settings are retained.
See README.md for the configuration files, backup locations and retry instructions.

Examples
  .\Uninstall-DevTools.ps1
  .\Uninstall-DevTools.ps1 -Components AntigravityApp,AntigravityCLI
  .\Uninstall-DevTools.ps1 -Components Documents,AntigravityApp -SettingsFor AntigravityApp
  .\Uninstall-DevTools.ps1 -Components Development -RemoveSettings -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [switch]$Interactive,
    [switch]$NonInteractive,
    [ValidateSet('Development','Documents','AgentEnv','AgentInstructions','Claude','Codex','ClaudeCLI','CodexCLI','AntigravityCLI','AntigravityApp','BuildTools','SharedCore')]
    [string[]]$Components = @(),
    [switch]$RemovePreExistingPackages,
    [switch]$RemoveSettings,
    [switch]$DeferUserRemoval,
    [ValidateSet('Development','Documents','Claude','Codex','AntigravityCLI','AntigravityApp','SharedCore')]
    [string[]]$SettingsFor = @()
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DevTools-Catalog.ps1')
# Reload the selector when this PowerShell session predates a kit update.
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1') -Force
$labels = [ordered]@{}
foreach ($key in $DevToolsComponentLabels.Keys) { $labels[$key] = $DevToolsComponentLabels[$key] }
$labels.AgentEnv = 'Shared Python agent environment (keep shared Chromium cache)'
$labels.AgentInstructions = 'DevTools managed agent instructions'
$labels.ClaudeCLI = 'Claude Code CLI (current account only, keep settings)'
$labels.CodexCLI = 'Codex CLI (current account only, keep settings)'
$labels.SharedCore = 'Shared uv and Python (requires removing the agent environment)'
$settingFamilies = @('Development','Documents','Claude','Codex','AntigravityCLI','AntigravityApp','SharedCore')

function Remove-MachinePaths([string[]]$Paths) {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    try {
        $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $normalized = @($Paths | ForEach-Object { $_.TrimEnd('\') })
        $remaining = @($raw -split ';' | Where-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') -notin $normalized })
        $key.SetValue('Path', ($remaining -join ';'), [Microsoft.Win32.RegistryValueKind]::ExpandString)
    } finally { $key.Close() }
    $env:Path = (@($env:Path -split ';' | Where-Object { $_.TrimEnd('\') -notin $normalized }) -join ';')
}

function Remove-MachineVariable([string]$Name, [string]$Expected) {
    if (@((Get-DevToolsJournal).Entries | Where-Object Name -eq $Name).Count) {
        Restore-DevToolsVariable $Name
        return
    }
    # Older installations have no journal. Only clean matching dedicated paths on migration.
    if ($state.SchemaVersion -ge 2 -and !($state.LegacySettings -and $Expected -like "$DevToolsRoot\*")) { return }
    if ([Environment]::GetEnvironmentVariable($Name, 'Machine') -eq $Expected) { Set-DevToolsEnvironmentValue $Name $null Machine }
}

function Remove-WingetFamily([string]$Family) {
    $ids = if ($Family -eq 'BuildTools') { @($DevToolsBuildToolsId) } else { @($DevToolsWinget[$Family]) }
    $ids = @(Get-DevToolsRemovalIds $ids $state.OwnedPackages ([bool]$RemovePreExistingPackages))
    if (!$ids.Count) { return }
    $winget = (Get-Command winget.exe -ErrorAction Stop).Source
    $failures = @()
    foreach ($id in $ids) {
        Write-Host "Removing $id (machine scope)..."
        & $winget uninstall --id $id --exact --scope machine --source winget --silent --accept-source-agreements --disable-interactivity | Out-Host
        if ($LASTEXITCODE -eq 0x8A150014) { Write-Host "$id is already absent." }
        elseif ($LASTEXITCODE -ne 0) { $failures += "$id (exit $LASTEXITCODE)"; continue }
        $remaining = @($state.OwnedPackages | Where-Object { $_ -and $_ -ne $id })
        $state | Add-Member -NotePropertyName OwnedPackages -NotePropertyValue $remaining -Force
        if ($state.AdoptedPackages) { $state.AdoptedPackages = @($state.AdoptedPackages | Where-Object { $_ -ne $id }) }
        Write-DevToolsState $marker $state
    }
    if ($failures.Count) { throw ('Uninstall failed: ' + ($failures -join ', ')) }
}

function Restore-DedicatedPath($Family, $Dir) {
    if ((Get-DevToolsJournal).Entries | Where-Object Name -eq "DedicatedPath.$Dir") {
        Update-DevToolsPathEntry $Family $Dir '' $false -Restore
    } elseif ($state.SchemaVersion -lt 3 -or $state.LegacyPaths) { Remove-MachinePaths @($Dir) }
}

function Remove-SharedAgentEnv {
    $envDir = Join-Path $DevToolsRoot 'envs\agent'
    Restore-DedicatedPath AgentEnv (Join-Path $envDir 'Scripts')
    Remove-MachineVariable 'DEVTOOLS_AGENT_PYTHON' (Join-Path $envDir 'Scripts\python.exe')
    Remove-DevToolsDirectory $DevToolsRoot 'envs\agent'
    Remove-DevToolsFile $DevToolsRoot 'bin\agent-python'
    Remove-DevToolsFile $DevToolsRoot 'bin\agent-python.cmd'
}

function Remove-SharedCore([bool]$CleanSettings) {
    $bin = Join-Path $DevToolsRoot 'bin'
    $pythonDir = Join-Path $DevToolsRoot 'python'
    if (Test-Path -LiteralPath (Join-Path $DevToolsRoot 'envs\agent') -PathType Container) { throw 'Remove the shared agent environment first.' }
    Restore-DedicatedPath SharedCore $bin
    Remove-MachineVariable 'UV_PYTHON_INSTALL_DIR' $pythonDir
    Remove-MachineVariable 'UV_PYTHON_BIN_DIR' $bin
    Remove-MachineVariable 'UV_PYTHON_DOWNLOADS' 'never'
    foreach ($file in @('uv.exe','uvx.exe','uvw.exe','uv.version','python.exe','python3.exe')) { Remove-DevToolsFile $DevToolsRoot "bin\$file" }
    foreach ($file in @(Get-ChildItem -LiteralPath $bin -File -Filter 'python3.*.exe' -ErrorAction SilentlyContinue | Where-Object Name -match '^python3\.\d+\.exe$')) { Remove-DevToolsFile $DevToolsRoot (Join-Path 'bin' $file.Name) }
    Remove-DevToolsDirectory $DevToolsRoot 'python'
    if ($CleanSettings) {
        $variables = Get-DevToolsCacheMap $DevToolsRoot
        foreach ($name in $variables.Keys) { Remove-MachineVariable $name $variables[$name] }
        Remove-MachineVariable 'UV_LINK_MODE' 'hardlink'
        Remove-MachineVariable 'PIP_REQUIRE_VIRTUALENV' '1'
        Remove-MachineVariable 'PYTHONUTF8' '1'
        Restore-DevToolsWriters $state
        if (!$managed.Count) { Update-DevToolsWindows -Restore }
        else { Write-Warning 'Keeping Windows settings while other tool families remain. Repeat SharedCore settings cleanup after removing them.' }
    }
}

if ($Interactive -and $NonInteractive) { throw 'Choose either -Interactive or -NonInteractive.' }
$showSelector = $Interactive -or (!$NonInteractive -and !$PSBoundParameters.ContainsKey('Components'))
if ($NonInteractive -and !$Components.Count) { throw '-NonInteractive requires an explicit -Components selection.' }
$selected = @($Components | Select-Object -Unique)
$clean = if ($RemoveSettings) { @($selected | Where-Object { $_ -in $settingFamilies }) } else { @($SettingsFor | Select-Object -Unique) }
if (@($clean | Where-Object { $_ -notin $selected }).Count) { throw 'SettingsFor must contain only selected components.' }
if ($showSelector) {
    $choice = Select-DevToolsRemoval $labels $selected @($clean) $settingFamilies
    if (!$choice.Accepted) { Write-Host 'Uninstallation cancelled.'; return }
    $selected = @($choice.Components)
    $clean = @($choice.Settings)
}
if (!$selected.Count) { Write-Host 'No tool families selected.'; return }

$maintenanceLock = Enter-DevToolsLock
$operation = $null
try {
Assert-DevToolsRoot
$marker = Join-Path $DevToolsRoot '.devtools-managed'
$state = Read-DevToolsState $marker Marker
if ($selected -contains 'SharedCore' -and (Test-Path -LiteralPath (Join-Path $DevToolsRoot 'envs\agent') -PathType Container) -and $selected -notcontains 'AgentEnv') { throw 'Select AgentEnv along with SharedCore because the shared venv depends on Python.' }
$summary = "Remove: $($selected -join ', ')`r`nRemove settings: $(if ($clean.Count) { $clean -join ', ' } else { 'none' })"
if ($RemovePreExistingPackages) { $summary += " (including pre-existing WinGet packages)" }
$cliFamilies = @('ClaudeCLI','CodexCLI')
$hasCli = @($selected | Where-Object { $_ -in $cliFamilies }).Count -gt 0
if ($hasCli) {
    $caller = [Security.Principal.WindowsIdentity]::GetCurrent()
    $summary += [Environment]::NewLine + "Claude Code / Codex CLI selections remove independent installations for $($caller.Name) only. Close CLI sessions first."
}
if ($showSelector -and !$WhatIfPreference) {
    $notice = "$summary`r`n`r`nClose the selected apps first. Other user accounts will finish user-level removal when they sign in. Clean MSIX removal deletes the application's container, which can include local sessions. Continue?"
    if ([Windows.Forms.MessageBox]::Show($notice, 'Confirm DevTools removal', 'YesNo', 'Warning') -ne 'Yes') { Write-Host 'Uninstallation cancelled.'; return }
}
if (!$PSCmdlet.ShouldProcess('DevTools installation and selected existing user profiles', $summary)) { return }

$options = [ordered]@{ Settings = @($clean | Sort-Object); IncludeExisting = [bool]$RemovePreExistingPackages }
if ($hasCli) { $options.CliSid = $caller.User.Value }
$operation = Start-DevToolsOperation $DevToolsRoot Uninstall $selected $options
if (!$operation) { exit 3 }
Backup-DevToolsMarker $marker $state

# Refresh the user-removal helper in the trusted kit before queuing work for other accounts.
$kit = Get-DevToolsChildPath $DevToolsRoot 'setup'
if (!(Test-Path -LiteralPath $kit -PathType Container)) { New-Item -ItemType Directory -Path $kit | Out-Null }
if ($PSScriptRoot -ine $kit) {
    $helperFiles = @(Get-DevToolsModuleFiles) + @('Uninstall-UserTools.ps1','Uninstall-DevTools.ps1','DevTools-Catalog.ps1','Install-DesktopApps.ps1')
    foreach ($file in $helperFiles) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $kit -Force
    }
}
$pending = @(Get-DevToolsUserRemovals)
$sids = @(Get-DevToolsProfileSids)
$failed = @()
$removed = @()
$managed = @($state.ToolFamilies | Where-Object { $_ })
if (!$state.PSObject.Properties['ToolFamilies']) {
    # Legacy setup tracked only the base and agy version. Preserve verification for the unselected families.
    if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Git\cmd\git.exe')) { $managed += 'Development' }
    if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Tesseract-OCR')) { $managed += 'Documents' }
    if ($state.AntigravityCliVersion) { $managed += 'AntigravityCLI' }
}
# Shared core is processed last, after the dependent environment has been removed.
foreach ($family in @($selected | Where-Object { $_ -ne 'SharedCore' }) + @($selected | Where-Object { $_ -eq 'SharedCore' })) {
    if ($operation.Completed -contains $family) { continue }
    Save-DevToolsOperation $DevToolsRoot $operation $family
    try {
        if ($family -in @('Development','Documents','AntigravityCLI','BuildTools')) {
            if ($family -eq 'Development') {
                $git = Join-Path $env:ProgramFiles 'Git\cmd\git.exe'
                if (Test-Path -LiteralPath $git) {
                    foreach ($entry in (Get-DevToolsJournal).Entries) {
                        if ($entry.Name.StartsWith('SafeDirectory.')) {
                            Update-DevToolsSafeDirectory $git $entry.Name.Substring(14) -Restore
                        }
                    }
                    Update-DevToolsGit $git 'core.longpaths' -Restore
                    Update-DevToolsGit $git 'core.autocrlf' -Restore
                }
                Update-DevToolsPolicy -Restore
            }
            Remove-WingetFamily $family
            if ($family -eq 'Documents') {
                foreach ($relative in 'LibreOffice\program','Pandoc','Tesseract-OCR') {
                    Update-DevToolsDocumentPath (Join-Path $env:ProgramFiles $relative) -Restore
                }
            }
            if ($family -eq 'AntigravityCLI') {
                Remove-MachineVariable 'AGY_CLI_DISABLE_AUTO_UPDATE' 'true'
                $state | Add-Member -NotePropertyName AntigravityCliVersion -NotePropertyValue '' -Force
            }
            $managed = @($managed | Where-Object { $_ -ne $family })
        } elseif ($family -in @('Claude','Codex','AntigravityApp')) {
            # Stop future provisioning first. Existing registrations are removed in the user's session,
            # where settings can be preserved safely before invoking the vendor/Windows uninstaller.
            & (Join-Path $PSScriptRoot 'Install-DesktopApps.ps1') -Remove -DesktopFamilies $family
        } elseif ($family -eq 'AgentEnv') {
            Remove-SharedAgentEnv
            $state | Add-Member -NotePropertyName AgentEnvInstalled -NotePropertyValue $false -Force
        } elseif ($family -eq 'AgentInstructions') {
            Remove-DevToolsManagedBlock $env:ProgramFiles 'ClaudeCode\CLAUDE.md'
            $state | Add-Member -NotePropertyName AgentInstructions -NotePropertyValue $false -Force
        } elseif ($family -eq 'SharedCore') {
            Remove-SharedCore ($clean -contains $family)
            $state | Add-Member -NotePropertyName CoreInstalled -NotePropertyValue $false -Force
            $state | Add-Member -NotePropertyName UvVersion -NotePropertyValue '' -Force
            $state | Add-Member -NotePropertyName PythonVersion -NotePropertyValue '' -Force
        }

        $isCli = $family -in $cliFamilies
        $targets = if ($isCli) { $caller.User.Value } else { $sids }
        $needsUserWork = $isCli -or $family -in @('Claude','Codex','AntigravityApp','AgentInstructions') -or ($clean -contains $family -and $family -in @('Development','Documents','AntigravityCLI','SharedCore'))
        if ($needsUserWork -and $targets) {
            $pending = @($pending | Where-Object { $_.Family -ne $family -or ($isCli -and $_.Sids -notcontains $targets) })
            $pending += [pscustomobject]@{ Family = $family; Id = $operation.Id; RemoveSettings = ($clean -contains $family); Sids = @($targets) }
            Set-DevToolsUserRemovals $pending
        }
        $state | Add-Member -NotePropertyName ToolFamilies -NotePropertyValue @($managed | Sort-Object -Unique) -Force
        $state | Add-Member -NotePropertyName FailedFamilies -NotePropertyValue @($state.FailedFamilies | Where-Object { $_ -and $_ -ne $family }) -Force
        Write-DevToolsState $marker $state
        $operation.Completed += $family
        Save-DevToolsOperation $DevToolsRoot $operation $family
        $removed += $family
        Write-Host "Processed $family."
    } catch {
        $failed += $family
        Write-Warning "$family removal failed: $($_.Exception.Message)"
    }
}

if ($pending.Count) {
    if (!$DeferUserRemoval) {
        try { Invoke-DevToolsConsoleTask 'DevTools-UserUninstall' (Join-Path $kit 'Uninstall-UserTools.ps1') 'Per-user uninstall' }
        catch { Write-Warning $_.Exception.Message; $failed += 'Per-user uninstall (retry at sign-in)' }
    }
    Write-Host 'Pending user removals will run when the affected users sign in. To retry, run the user helper without elevation.'
}
Write-Host ('Processed families: ' + ($removed -join ', '))
Write-Host 'Shared caches, models and project files were retained. Sign out/in to refresh PATH.'
if ($failed.Count) {
    Save-DevToolsOperation $DevToolsRoot $operation Finish RecoveryRequired $failed
    Write-Warning ('Requires retry: ' + ($failed -join ', '))
    exit 3
}
Save-DevToolsOperation $DevToolsRoot $operation Finish Completed
} catch {
    if ($operation) { Save-DevToolsOperation $DevToolsRoot $operation $operation.Step RecoveryRequired @($_.Exception.GetType().Name) }
    throw
} finally { Exit-DevToolsLock $maintenanceLock }
