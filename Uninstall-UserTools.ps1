#Requires -Version 5.1
<#
Processes pending app and settings removals recorded by Uninstall-DevTools.ps1 for this user's SID.
Runs with the user's normal interactive token at sign-in or on demand. Rerun without elevation after
closing an app if a removal needs to be retried. Logs and any retained app-data backups are under
%LOCALAPPDATA%\DevTools. Reinstalling a selected family cancels its pending removal.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run the user uninstall helper without elevation.' }
$profilePath = [Environment]::GetFolderPath('UserProfile')
$local = [Environment]::GetFolderPath('LocalApplicationData')
$roaming = [Environment]::GetFolderPath('ApplicationData')
$sid = $identity.User.Value
$stateKey = 'HKCU:\Software\DevTools\UserUninstall'
$logDir = Join-Path $local 'DevTools'
$log = Join-Path $logDir 'uninstall.log'

function Write-UninstallLog([string]$Message) {
    if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Add-Content -LiteralPath $log -Encoding UTF8 -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Write-Host $Message
}

function Save-AppData([string]$Source, [string]$Family, [string]$OperationId, [string]$Name) {
    if (!(Test-Path -LiteralPath $Source -PathType Container)) { return }
    $destination = Get-DevToolsChildPath $local "DevTools\UninstallBackups\$Family\$OperationId\$Name"
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    # Preserve the package's file-based settings/data before Windows removes its container.
    # Never follow directory junctions or symbolic links out of the application data directory.
    $robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    & $robocopy $Source $destination /E /COPY:DAT /DCOPY:DAT /XJ /SL /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Host
    if ($LASTEXITCODE -ge 8) { throw "Could not back up $Family data (robocopy exit $LASTEXITCODE). Close the app and retry before uninstalling." }
    Write-UninstallLog "Retained $Family data in $destination"
}

function Remove-UserMsix([string]$Family, [string]$Package, [bool]$RemoveSettings, [string]$OperationId) {
    foreach ($app in @(Get-AppxPackage -Name $Package | Where-Object { $_.Name -eq $Package })) {
        if (!$RemoveSettings) {
            $data = Get-DevToolsChildPath $local (Join-Path 'Packages' $app.PackageFamilyName)
            # Exclude Windows-owned container metadata and temporary state; retain the app's file data.
            foreach ($directory in @('LocalState', 'RoamingState', 'LocalCache')) {
                $source = Get-DevToolsChildPath $data $directory
                Save-AppData $source $Family $OperationId (Join-Path $app.PackageFamilyName $directory)
            }
        }
        Remove-AppxPackage -Package $app.PackageFullName -Confirm:$false
    }
    if (Get-AppxPackage -Name $Package | Where-Object { $_.Name -eq $Package }) { throw "$Package is still registered for this user." }
}

function Remove-UserAntigravity([bool]$RemoveSettings, [string]$OperationId) {
    $entries = @(Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object {
            $_.PSChildName.Trim('{}') -eq '121a0be4-63bd-531e-acf8-fc3924c7e984' -or
            ($_.DisplayName -eq 'Antigravity' -and $_.Publisher -like 'Google*' -and $_.DisplayVersion -match '^(?:[2-9]|[1-9]\d+)\.')
        })
    $defaultDir = Join-Path $local 'Programs\Antigravity'
    $uninstallers = @(foreach ($entry in $entries) {
            if ($entry.InstallLocation) { Join-Path $entry.InstallLocation.Trim('"') 'Uninstall Antigravity.exe' }
            elseif ($entry.UninstallString -match '^"([^"\r\n]+\.exe)"') { $Matches[1] }
            elseif ($entry.UninstallString -match '^(.+?\.exe)(?:\s|$)') { $Matches[1] }
        })
    $defaultExe = Join-Path $defaultDir 'Antigravity.exe'
    if ((Test-Path -LiteralPath $defaultExe -PathType Leaf) -and (Get-Item -LiteralPath $defaultExe).VersionInfo.ProductVersion -match '^(?:[2-9]|[1-9]\d+)\.') {
        $uninstallers += (Join-Path $defaultDir 'Uninstall Antigravity.exe')
    }
    if ($entries.Count -and !$uninstallers.Count) { throw 'Antigravity registration exists but its uninstaller could not be located.' }
    foreach ($exe in @($uninstallers | Sort-Object -Unique)) {
        if ((Split-Path $exe -Leaf) -ine 'Uninstall Antigravity.exe') { throw 'Unexpected Antigravity uninstaller; remove it through Windows Settings.' }
        if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {
            if (Test-Path -LiteralPath (Join-Path (Split-Path $exe -Parent) 'Antigravity.exe') -PathType Leaf) { throw "Antigravity uninstaller missing: $exe" }
            continue
        }
        if (!$RemoveSettings) { Save-AppData (Get-DevToolsChildPath $roaming 'Antigravity') 'AntigravityApp' $OperationId 'Roaming-Antigravity' }
        $process = Start-Process -FilePath $exe -ArgumentList '/S' -Wait -PassThru
        if ($process.ExitCode -ne 0 -or (Test-Path -LiteralPath (Join-Path (Split-Path $exe -Parent) 'Antigravity.exe') -PathType Leaf)) { throw "Antigravity uninstall failed (exit $($process.ExitCode)). Close the app and retry." }
    }
}

function Remove-UserSettings([string]$Family) {
    # Explicit configuration files only. Shared agent configuration, projects, credentials,
    # repositories, models, and unrelated application data are not swept recursively.
    $files = switch ($Family) {
        'Development' {
            @{ Base = $profilePath; Files = @('.gitconfig', '.config\git\config', '.npmrc', '.config\gh\config.yml') }
            @{ Base = $roaming; Files = @('Code\User\settings.json', 'Code\User\keybindings.json', 'GitHub CLI\config.yml') }
        }
        'Documents' { @{ Base = $roaming; Files = @('LibreOffice\4\user\registrymodifications.xcu', 'pandoc\defaults.yaml', 'pandoc\defaults.yml') } }
        'Claude' { @{ Base = $roaming; Files = @('Claude\config.json', 'Claude\settings.json', 'Claude\claude_desktop_config.json') } }
        'Codex' { @{ Base = $roaming; Files = @('Codex\config.json', 'Codex\settings.json') } }
        'AntigravityCLI' { @{ Base = $profilePath; Files = @('.gemini\antigravity-cli\settings.json', '.gemini\antigravity-cli\keybindings.json') } }
        'AntigravityApp' { @{ Base = $roaming; Files = @('Antigravity\config.json', 'Antigravity\settings.json', 'Antigravity\Preferences') } }
        'SharedCore' { @{ Base = $roaming; Files = @('uv\uv.toml') } }
    }
    foreach ($group in $files) {
        foreach ($file in $group.Files) { Remove-DevToolsFile $group.Base $file }
    }
}

$pending = @(Get-DevToolsUserRemovals | Where-Object { $_.Sids -contains $sid })
if (!$pending.Count) { return }
$mutex = New-Object System.Threading.Mutex($false, 'Local\DevToolsUserUninstall')
$locked = $false
try {
    try { $locked = $mutex.WaitOne([TimeSpan]::FromMinutes(5)) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'Another user uninstall is still running.' }
    if (!(Test-Path -LiteralPath $stateKey)) { New-Item -Path $stateKey -Force | Out-Null }
    $failed = $false
    foreach ($operation in $pending) {
        $family = [string]$operation.Family
        $id = [string]$operation.Id
        if ($family -notin @('Development','Documents','Claude','Codex','AntigravityCLI','AntigravityApp','AgentInstructions','SharedCore') -or $id -notmatch '^[0-9a-fA-F]{32}$' -or $operation.RemoveSettings -isnot [bool]) { throw 'Invalid pending user removal.' }
        $done = Get-ItemProperty -LiteralPath $stateKey -Name $family -ErrorAction SilentlyContinue
        if ($done.$family -eq $id) { continue }
        # The admin may have reinstalled this family and cancelled the operation while we were waiting.
        if (!(Get-DevToolsUserRemovals | Where-Object { $_.Family -eq $family -and $_.Id -eq $id })) { continue }
        try {
            Write-UninstallLog "Removing $family for $($identity.Name)."
            switch ($family) {
                'Claude' { Remove-UserMsix $family 'Claude' ([bool]$operation.RemoveSettings) $id }
                'Codex' { Remove-UserMsix $family 'OpenAI.Codex' ([bool]$operation.RemoveSettings) $id }
                'AntigravityApp' { Remove-UserAntigravity ([bool]$operation.RemoveSettings) $id }
                'AgentInstructions' {
                    Remove-DevToolsManagedBlock $profilePath '.codex\AGENTS.md'
                    Remove-DevToolsManagedBlock $profilePath '.codex\AGENTS.override.md'
                    Remove-DevToolsManagedBlock $profilePath '.gemini\GEMINI.md'
                }
            }
            if ($operation.RemoveSettings) { Remove-UserSettings $family }
            New-ItemProperty -LiteralPath $stateKey -Name $family -Value $id -PropertyType String -Force | Out-Null
            Write-UninstallLog "Completed $family."
        } catch {
            $failed = $true
            Write-UninstallLog "ERROR $family - $($_.Exception.Message)"
        }
    }
    if ($failed) { throw "Some user removals need retrying. See $log." }
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
