#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
Installs or updates selected desktop apps for every account on the machine.

Claude and Codex MSIX packages are provisioned for existing and future accounts. They update themselves
after installation. The latest available winget version is resolved at run time. Matching or newer
provisioned packages are reused.
Codex's generated runtime is checked in the signed-in console user's session. If the paths are stale
and the desktop app is closed, the current registered app is opened to regenerate its configuration.

Antigravity App uses a per-user EXE installer. The kit caches the verified installer under C:\DevTools,
attempts installation in the signed-in console user's limited interactive session, and installs it for
other accounts at sign-in. The common Antigravity (DevTools) shortcut installs the app if needed and
then opens it.

Each account retains its own app settings and data. Claude's Cowork VM is created per user under
%LOCALAPPDATA%\Claude-Data when used.

-DesktopFamilies selects Claude, Codex or AntigravityApp. All three are selected by default.
-Remove stops the selected provisioning and Antigravity's automatic installation when selected.
Existing user installations remain available. Use Uninstall-DevTools.ps1 to remove those too.
#>
[CmdletBinding()]
param(
    [switch]$Remove,
    [System.Collections.Generic.List[string]]$Failures,
    [ValidateSet('Claude', 'Codex', 'AntigravityApp')]
    [string[]]$DesktopFamilies = @('Claude', 'Codex', 'AntigravityApp')
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'Winget-Helpers.ps1')
. (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')

$scriptLock = Enter-DevToolsLock
try {
$Apps = @(
    @{ Family = 'Claude'; WingetId = 'Anthropic.Claude'; Package = 'Claude' }   # Claude (includes Cowork)
    @{ Family = 'Codex';  WingetId = 'OpenAI.ChatGPT';   Package = 'OpenAI.Codex' }   # Codex desktop app
)
$Apps = @($Apps | Where-Object { $DesktopFamilies -contains $_.Family })
$antigravityId = 'Google.Antigravity'
$root = 'C:\DevTools'
$stateFile = Join-Path $root '.desktop-apps.json'
$antigravityInstaller = Join-Path $root 'Antigravity-Setup.exe'
$runKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
$runName = 'DevToolsAntigravityApp'
$taskName = 'DevTools-AntigravityInstall'
$shortcutPath = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Antigravity (DevTools).lnk'
$failed = @()
$previous = if (Test-Path -LiteralPath $stateFile) { Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json }
$provisioned = @($previous.Packages | Where-Object { $_ })
$requested = @($provisioned + @($previous.RequestedPackages | Where-Object { $_ }) | Sort-Object -Unique)
$antigravityRequested = [bool]$previous.AntigravityApp
$antigravityVersion = [string]$previous.AntigravityInstallerVersion
$antigravityHash = [string]$previous.AntigravityInstallerHash
$antigravityArch = [string]$previous.AntigravityInstallerArchitecture

$selectedIds = @($Apps | ForEach-Object WingetId)
if ($DesktopFamilies -contains 'AntigravityApp') { $selectedIds += 'Google.Antigravity' }
$failedPackages = @($previous.FailedPackages | Where-Object { $_ -and $_ -notin $selectedIds })

function Save-DesktopState {
    Write-DevToolsState $stateFile ([ordered]@{
        FailedPackages = @($failedPackages | Sort-Object -Unique)
        Packages = @($provisioned | Sort-Object -Unique)
        RequestedPackages = @($requested | Sort-Object -Unique)
        AntigravityApp = $antigravityRequested
        AntigravityInstallerVersion = $antigravityVersion
        AntigravityInstallerHash = $antigravityHash
        AntigravityInstallerArchitecture = $antigravityArch
    })
}

function Get-Provisioned([string]$Package) {
    Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $Package |
        Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
}
function Read-MsixIdentity([string]$Path) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $zip.GetEntry('AppxManifest.xml')
        if (!$entry) { $entry = $zip.GetEntry('AppxMetadata/AppxBundleManifest.xml') }
        $reader = [IO.StreamReader]::new($entry.Open())
        try { [xml]$manifest = $reader.ReadToEnd() } finally { $reader.Close() }
    } finally { $zip.Dispose() }
    $manifest.DocumentElement.Identity
}


if ($Remove) {
    foreach ($app in $Apps) {
        $packages = @(Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $app.Package)
        foreach ($p in $packages) {
            Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName | Out-Null
            Write-Host "No longer provisioning $($app.Package) (existing users keep it)."
        }
        $provisioned = @($provisioned | Where-Object { $_ -ne $app.Package })
        $requested = @($requested | Where-Object { $_ -ne $app.Package })
    }
    if ($DesktopFamilies -contains 'AntigravityApp') {
        Remove-ItemProperty -LiteralPath $runKey -Name $runName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskPath '\' -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $shortcutPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $antigravityInstaller -Force -ErrorAction SilentlyContinue
        $antigravityRequested = $false
        $antigravityVersion = ''; $antigravityHash = ''; $antigravityArch = ''
        Write-Host 'No longer installing Antigravity App at sign-in (existing users keep it).'
    }
    if ($requested.Count -or $antigravityRequested) { Save-DesktopState }
    else { Remove-Item -LiteralPath $stateFile -Force -ErrorAction SilentlyContinue }
    return
}

$winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
if (!(Test-Path -LiteralPath $root)) { throw "$root not found; run Setup-DevTools.ps1 first." }
if ($winget) { Update-WingetCatalog $winget }

foreach ($app in $Apps) {
    $requested += $app.Package
    $tmp = $null
    try {
        $current = Get-Provisioned $app.Package
        $targetVersion = if ($winget) { Get-WingetCatalogVersion $winget $app.WingetId }
        if ($current -and (Test-VersionAtLeast $current.Version $targetVersion)) {
            Write-Host "$($app.Package) $($current.Version) is already provisioned (requested: $targetVersion). Skipping download."
            $provisioned += $app.Package
            continue
        }
        if ($current -and !$targetVersion) {
            Write-Warning "Could not check the latest version of $($app.WingetId). Keeping the existing provisioned package."
            $provisioned += $app.Package
            $failed += $app.WingetId
            continue
        }
        if (!$winget) { throw 'winget not found; install/update App Installer first.' }

        # Download into an admin-only folder under C:\DevTools (inherits its ACL).
        $tmp = Join-Path $root ('install-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $wgArgs = @('download', '--id', $app.WingetId, '--exact', '--source', 'winget', '--scope', 'machine',
            '--download-directory', $tmp, '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
        if ($targetVersion) { $wgArgs += @('--version', $targetVersion) }
        & $winget @wgArgs | Out-Host   # winget verifies the installer hash from its manifest
        if ($LASTEXITCODE -ne 0) { throw "winget download failed (exit $LASTEXITCODE)" }

        $msix = Get-ChildItem -LiteralPath $tmp -Recurse -File -Include *.msix, *.msixbundle | Select-Object -First 1
        if (!$msix) { throw 'winget did not return an MSIX installer' }
        $sig = Get-AuthenticodeSignature -LiteralPath $msix.FullName
        if ($sig.Status -ne 'Valid') { throw "MSIX signature is $($sig.Status)" }
        $id = Read-MsixIdentity $msix.FullName
        if ($id.Name -ne $app.Package) { throw "MSIX is '$($id.Name)', expected '$($app.Package)'" }

        $current = Get-Provisioned $app.Package
        if ($current -and [version]$current.Version -ge [version]$id.Version) {
            Write-Host "$($app.Package) $($current.Version) is already provisioned."
        } else {
            Add-AppxProvisionedPackage -Online -PackagePath $msix.FullName -SkipLicense | Out-Null
            Write-Host "Provisioned $($app.Package) $($id.Version) for all accounts."
        }
        $provisioned += $app.Package
    } catch {
        Write-Warning "$($app.WingetId): $($_.Exception.Message)"
        $failed += $app.WingetId
    } finally {
        if ($tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

if ($DesktopFamilies -contains 'Codex' -and $provisioned -contains 'OpenAI.Codex' -and $failed -notcontains 'OpenAI.ChatGPT') {
    $runtimeCheck = Join-Path $root 'setup\Test-CodexComputerUse.ps1'
    if (Test-Path -LiteralPath $runtimeCheck -PathType Leaf) {
        try { Invoke-DevToolsConsoleTask 'DevTools-CodexRuntimeCheck' $runtimeCheck 'Codex Computer Use runtime check' -Repair }
        catch { Write-Warning "Codex runtime check: $($_.Exception.Message). Run Test-CodexComputerUse.ps1 -Repair without elevation after quitting the desktop app." }
    }
}

# Antigravity App must be installed by the individual user, using the verified shared download.
if ($DesktopFamilies -contains 'AntigravityApp') {
    $antigravityRequested = $true
    $tmp = $null
    try {
        $helper = Join-Path $root 'setup\Install-AntigravityApp.ps1'
        if (!(Test-Path -LiteralPath $helper -PathType Leaf)) { throw 'Run Install-DevTools.ps1 to refresh the setup kit first.' }
        $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
        $architecture = switch ($arch) { 'AMD64' { 'x64' } 'ARM64' { 'arm64' } default { throw "Unsupported Antigravity architecture: $arch" } }
        if (!$winget) { throw 'winget not found; install/update App Installer first.' }
        $latest = Get-WingetCatalogVersion $winget $antigravityId
        if (!$latest) { throw 'Could not resolve the latest Antigravity App version from winget. Keeping any existing cached installer.' }
        $expectedHash = Get-WingetInstallerHash $winget $antigravityId $latest 'user' $architecture
        if (!$expectedHash -and $antigravityVersion -eq $latest -and $antigravityArch -eq $architecture -and $antigravityHash -match '^[0-9a-fA-F]{64}$') {
            $expectedHash = $antigravityHash  # Metadata for a previously verified WinGet download.
        }
        if ($expectedHash -and (Test-Path -LiteralPath $antigravityInstaller -PathType Leaf) -and (Get-FileHash -LiteralPath $antigravityInstaller).Hash -eq $expectedHash) {
            Write-Host "Antigravity App $latest installer is already cached and verified. Skipping download."
            $antigravityHash = $expectedHash
        } else {
            $tmp = Join-Path $root ('antigravity-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmp | Out-Null
            & $winget download --id $antigravityId --exact --source winget --scope user --architecture $architecture --version $latest --download-directory $tmp --accept-source-agreements --accept-package-agreements --disable-interactivity | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Antigravity App winget download failed (exit $LASTEXITCODE)." }
            $installers = @(Get-ChildItem -LiteralPath $tmp -Recurse -File -Filter '*.exe')
            if ($installers.Count -ne 1) { throw 'Expected exactly one Antigravity App EXE installer from winget.' }
            $downloadHash = (Get-FileHash -LiteralPath $installers[0].FullName).Hash
            if ($expectedHash -and $downloadHash -ne $expectedHash) { throw 'Antigravity App installer SHA256 mismatch.' }
            Move-Item -LiteralPath $installers[0].FullName -Destination $antigravityInstaller -Force
            $antigravityHash = $downloadHash  # WinGet verified this download against its manifest.
        }
        $antigravityVersion = $latest
        $antigravityArch = $architecture
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $helper
        $command = '"{0}" {1}' -f $powershell, $arguments
        if (!(Test-Path -LiteralPath $runKey)) { New-Item -Path $runKey -Force | Out-Null }
        New-ItemProperty -LiteralPath $runKey -Name $runName -Value $command -PropertyType String -Force | Out-Null

        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $powershell
        $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Launch' -f $helper
        $shortcut.WorkingDirectory = $root
        $shortcut.IconLocation = "$antigravityInstaller,0"
        $shortcut.Description = 'Install if needed and open Antigravity App'
        $shortcut.Save()
        Write-Host "Antigravity App $antigravityVersion is available from Start > Antigravity (DevTools)."
        try { Invoke-DevToolsConsoleTask $taskName $helper 'Antigravity App installation' }
        catch { Write-Warning "Immediate Antigravity App installation: $($_.Exception.Message)" }
    } catch {
        Write-Warning "Google.Antigravity: $($_.Exception.Message)"
        $failed += 'Google.Antigravity'
    } finally {
        if ($tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# Read by Test-DevTools.ps1 (which runs non-elevated and can't query provisioning itself).
$failedPackages += $failed
Save-DesktopState
$completed = @($Apps | Where-Object { $_.WingetId -notin $failed } | ForEach-Object Family)
if ($DesktopFamilies -contains 'AntigravityApp' -and 'Google.Antigravity' -notin $failed) { $completed += 'AntigravityApp' }
if ($completed.Count) { Clear-DevToolsUserRemovals $completed }
if ($failed.Count) {
    if ($null -eq $Failures) { throw ('Not provisioned: ' + ($failed -join ', ')) }
    foreach ($failure in $failed) { $Failures.Add($failure) }
}
Write-Host 'Existing accounts get the apps at their next sign-in.'
} finally { Exit-DevToolsLock $scriptLock }
