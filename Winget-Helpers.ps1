#Requires -Version 5.1
# Read package versions without installing anything. Winget list supports a machine-scope filter,
# but its console output is tabular, so match the exact ID instead of localized column headers.
function Get-WingetOutput([string]$Exe, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    $output = (& $Exe @Arguments 2>&1 | Out-String)
    if ($LASTEXITCODE -eq 0) { return ($output -replace '\x1b\[[0-?]*[ -/]*[@-~]', '') }
}

function Update-WingetCatalog([string]$Exe) {
    $ErrorActionPreference = 'Continue'
    & $Exe source update --name winget --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not refresh the WinGet source. Version checks will use the available catalog.' }
}

function Get-WingetInstalledVersion([string]$Exe, [string]$Id, [ref]$Absent) {
    $output = Get-WingetOutput $Exe @('list', '--id', $Id, '--exact', '--source', 'winget', '--scope', 'machine', '--accept-source-agreements', '--disable-interactivity')
    # Empty output may also mean a catalog error or truncated columns.
    if ($Absent) { $Absent.Value = $LASTEXITCODE -eq 0x8A150014 }
    if (!$output) { return }
    ConvertFrom-DevToolsWingetList $output $Id
}

function ConvertFrom-DevToolsWingetList([string]$OutputText, [string]$Id) {
    $pattern = '(?m)^[^\r\n]*[ \t]+' + [regex]::Escape($Id) + '[ \t]+(?<version>[^\s]+)'
    foreach ($match in [regex]::Matches($OutputText, $pattern)) { $match.Groups['version'].Value }
}

function Get-WingetCatalogVersion([string]$Exe, [string]$Id) {
    # `show --versions` lists the latest release first, independently of the display language.
    $output = Get-WingetOutput $Exe @('show', '--id', $Id, '--exact', '--source', 'winget', '--versions', '--accept-source-agreements', '--disable-interactivity')
    if (!$output) { return }
    ConvertFrom-DevToolsWingetCatalog $output
}

function ConvertFrom-DevToolsWingetCatalog([string]$OutputText) {
    $match = [regex]::Match($OutputText, '(?m)^[ \t]*-{3,}[ \t]*\r?\n[ \t]*(?<version>\d[^\s]*)[ \t]*\r?$')
    if ($match.Success) { return $match.Groups['version'].Value }
}

function Get-WingetInstallerHash([string]$Exe, [string]$Id, [string]$Version, [string]$Scope, [string]$Architecture) {
    $output = Get-WingetOutput $Exe @('show', '--id', $Id, '--exact', '--source', 'winget', '--version', $Version, '--scope', $Scope, '--architecture', $Architecture, '--accept-source-agreements', '--disable-interactivity')
    if (!$output) { return }
    $match = [regex]::Match($output, '(?im)^[ \t]*[^\r\n:]*SHA256[ \t]*:[ \t]*([0-9a-f]{64})[ \t]*\r?$')
    if ($match.Success) { return $match.Groups[1].Value.ToUpperInvariant() }
}

function ConvertTo-ComparableVersion([string]$Value) {
    if ($Value -notmatch '^\d+(?:\.\d+){0,3}$') { return }
    $parts = @($Value.Split('.'))
    while ($parts.Count -lt 4) { $parts += '0' }
    $version = $null
    if ([version]::TryParse(($parts -join '.'), [ref]$version)) { return $version }
}

function Test-VersionAtLeast([string]$Installed, [string]$Required) {
    if (!$Installed -or !$Required) { return $false }
    if ($Installed -eq $Required) { return $true }
    # MSIX versions normally have four components; winget versions may omit trailing zeros.
    $current = ConvertTo-ComparableVersion $Installed
    $target = ConvertTo-ComparableVersion $Required
    return ($null -ne $current -and $null -ne $target -and $current -ge $target)
}

function Install-DevToolsPackage([hashtable]$Context, [string]$Exe, [string]$Id, [string[]]$Extra = @()) {
    $inventory = $Context.Owned
    $preExisting = $Context.Existing
    $previousState = $Context.Marker
    $resolvedWingetVersions = $Context.Versions
    $RunContext = $Context.Run
    $absent = $false
    $installed = @(Get-WingetInstalledVersion $Exe $Id ([ref]$absent))
    if ($installed.Count -and !$inventory.ContainsKey($Id) -and $null -ne $preExisting) { $preExisting[$Id] = $true }
    if ($absent -and $null -ne $preExisting) {
        $preExisting.Remove($Id)
        $inventory.Remove($Id)
        if ($previousState.AdoptedPackages) {
            $previousState.AdoptedPackages = @($previousState.AdoptedPackages | Where-Object { $_ -ne $Id })
        }
    }
    $target = Get-WingetCatalogVersion $Exe $Id
    if (!$target) { Write-Warning "Cannot resolve $Id version."; return $false }
    $build = $Id -eq $Context.BuildId
    foreach ($current in $installed) {
        if (Test-VersionAtLeast $current $target) {
            if ($build -and !(Test-DevToolsCompiler)) {
                Write-Warning 'Add the C++ workload to the existing Build Tools instance in Visual Studio Installer.'
                return $false
            }
            $resolvedWingetVersions[$Id] = $current
            Write-Host "$Id $current is current."
            return $true
        }
    }
    $wgArgs = @('install', '--id', $Id, '--exact', '--source', 'winget', '--scope', 'machine',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($target) { $wgArgs += @('--version', $target) }
    # Out-Host: keep winget output out of the function's return value (true/false).
    $wgArgs += $Extra
    & $Exe @wgArgs | Out-Host
    $installedExit = $LASTEXITCODE
    if ($installedExit -eq 3010 -and $RunContext.Operation) { $RunContext.Operation.Restart = $true }
    if ($installedExit -ne 3010 -and $installedExit -notin @(0, -1978335135, -1978335189)) { Write-Warning "Check installation of $Id (exit $LASTEXITCODE)"; return $false }
    $after = @(Get-WingetInstalledVersion $Exe $Id | Where-Object { Test-VersionAtLeast $_ $target })
    if ($absent -and $after.Count -and $installedExit -in 0,3010) {
        $inventory[$Id] = $true
    }
    if (!$after.Count -or ($build -and !(Test-DevToolsCompiler))) {
        Write-Warning "Could not verify $Id after installation."
        return $false
    }
    $resolvedWingetVersions[$Id] = $after[0]
    $true
}
