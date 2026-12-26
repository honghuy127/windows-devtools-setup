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
    $pattern = '(?m)^[^\r\n]*[ \t]+' + [regex]::Escape($Id) + '[ \t]+(?<version>[^\s]+)'
    foreach ($match in [regex]::Matches($output, $pattern)) { $match.Groups['version'].Value }
}

function Get-WingetCatalogVersion([string]$Exe, [string]$Id) {
    # `show --versions` lists the latest release first, independently of the display language.
    $output = Get-WingetOutput $Exe @('show', '--id', $Id, '--exact', '--source', 'winget', '--versions', '--accept-source-agreements', '--disable-interactivity')
    if (!$output) { return }
    $match = [regex]::Match($output, '(?m)^[ \t]*-{3,}[ \t]*\r?\n[ \t]*(?<version>\d[^\s]*)[ \t]*\r?$')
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
