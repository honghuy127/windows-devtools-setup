#Requires -Version 5.1
<#
Installs Antigravity in the current user's session using the shared, verified installer.
Runs at sign-in and when setup starts an interactive user task. -Launch also opens the app.
Can be run manually without elevation to retry installation. -Check reports installation status.
An existing standalone Antigravity installation at the cached installer version or newer is reused.
An older installation is updated when the app is closed. Installation messages and failures are
recorded in %LOCALAPPDATA%\DevTools\Antigravity-install.log.
#>
[CmdletBinding()]
param([switch]$Check, [switch]$Launch)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1')

$localAppData = [Environment]::GetFolderPath('LocalApplicationData')
$defaultExe = Join-Path $localAppData 'Programs\Antigravity\Antigravity.exe'
function Get-AntigravityAppPath {
    # Accept the current product code and newer standalone app registrations.
    $entries = Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object {
            $_.PSChildName.Trim('{}') -eq '121a0be4-63bd-531e-acf8-fc3924c7e984' -or
            ($_.DisplayName -eq 'Antigravity' -and $_.Publisher -like 'Google*' -and $_.DisplayVersion -match '^(?:[2-9]|[1-9]\d+)\.')
        }
    foreach ($entry in $entries) {
        if ($entry.InstallLocation) {
            $exe = Join-Path $entry.InstallLocation.Trim('"') 'Antigravity.exe'
            if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
        }
        if ($entry.DisplayIcon) {
            $exe = ($entry.DisplayIcon -replace ',\s*\d+$', '').Trim('"')
            if ((Split-Path $exe -Leaf) -ieq 'Antigravity.exe' -and (Test-Path -LiteralPath $exe -PathType Leaf)) { return $exe }
        }
    }
    # Installers can register the uninstall entry later, or use a different product code.
    if (Test-Path -LiteralPath $defaultExe -PathType Leaf) {
        $file = Get-Item -LiteralPath $defaultExe
        if ($file.VersionInfo.ProductVersion -match '^(?:[2-9]|[1-9]\d+)\.') { return $defaultExe }
    }
}

if ($Check) { return [bool](Get-AntigravityAppPath) }
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script without elevation, in the account that will use Antigravity.'
}

$logDir = Join-Path $localAppData 'DevTools'
$log = Join-Path $logDir 'Antigravity-install.log'
$installer = 'C:\DevTools\Antigravity-Setup.exe'
$targetVersion = if (Test-Path -LiteralPath $installer -PathType Leaf) { (Get-Item -LiteralPath $installer).VersionInfo.ProductVersion }
function Test-AntigravityNeedsUpdate([string]$AppPath) {
    if (!$AppPath) { return $true }
    if (!$targetVersion) { return $false }
    $current = (Get-Item -LiteralPath $AppPath).VersionInfo.ProductVersion
    if (!(ConvertTo-ComparableVersion $current) -or !(ConvertTo-ComparableVersion $targetVersion)) { return $false }
    return !(Test-VersionAtLeast $current $targetVersion)
}
function Write-InstallLog([string]$Message) {
    if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Add-Content -LiteralPath $log -Encoding UTF8 -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
}

try {
    $app = Get-AntigravityAppPath
    if (Test-AntigravityNeedsUpdate $app) {
        # The logon task, an on-demand install and the Start menu shortcut may run together.
        $mutex = New-Object System.Threading.Mutex($false, 'Local\DevToolsAntigravityInstall')
        $locked = $false
        try {
            try { $locked = $mutex.WaitOne([TimeSpan]::FromMinutes(5)) } catch [Threading.AbandonedMutexException] { $locked = $true }
            if (!$locked) { throw 'Another Antigravity installation is still running. Try again shortly.' }
            $app = Get-AntigravityAppPath
            if (Test-AntigravityNeedsUpdate $app) {
                if (!(Test-Path -LiteralPath $installer -PathType Leaf)) { throw 'Antigravity installer missing. Rerun Install-DesktopApps.ps1 as administrator.' }
                $running = if ($app) { Get-Process -Name Antigravity -ErrorAction SilentlyContinue | Where-Object Path -eq $app }
                if ($running) { Write-InstallLog 'Antigravity update deferred until the app is closed. Retry this script after quitting the app.' }
                else {
                    $arguments = @('/S')
                    if ($app) { $arguments += '--updated' }
                    Write-Host 'Installing or updating Antigravity App for this account. Please wait...'
                    Write-InstallLog "Starting installer as $($identity.Name)."
                    $process = Start-Process -FilePath $installer -ArgumentList $arguments -PassThru
                    $process.WaitForExit()
                    $app = Get-AntigravityAppPath
                    if ($process.ExitCode -ne 0 -or !$app -or (Test-AntigravityNeedsUpdate $app)) { throw "Antigravity App installation or update did not reach the cached installer version (exit $($process.ExitCode))." }
                    Write-InstallLog "Installed $app"
                    Write-Host 'Antigravity App is ready for this account.'
                }
            }
        } finally {
            if ($locked) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
    if ($Launch) { Start-Process -FilePath $app }
} catch {
    $message = $_.Exception.Message
    try { Write-InstallLog "ERROR: $message" } catch { Write-Warning 'Could not write the installation log.' }
    if ($Launch) {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show("$message`r`n`r`nInstallation log: $log", 'Antigravity installation', 'OK', 'Error')
    }
    throw
}
