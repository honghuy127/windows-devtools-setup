#Requires -Version 5.1
<#
Checks the current user's generated Codex Computer Use and Browser runtime paths.
Run without elevation in the Windows account that uses Codex desktop.

-Repair opens the registered desktop app when stale runtime paths are detected and the desktop app
is closed. The desktop app regenerates its own configuration. No plugin, runtime or policy is edited.
-PassThru returns the diagnostic result for Test-DevTools.ps1.
#>
[CmdletBinding()]
param([switch]$Repair, [switch]$PassThru)
$ErrorActionPreference = 'Stop'

function Get-CodexRuntimeReport($Package) {
    $homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex' }
    $python = 'C:\DevTools\bin\python.exe'
    $checker = Join-Path $PSScriptRoot 'codex-runtime-check.py'
    if (!(Test-Path -LiteralPath $python -PathType Leaf) -or !(Test-Path -LiteralPath $checker -PathType Leaf)) {
        return [pscustomobject]@{ state = 'checker_unavailable' }
    }
    $output = & $python -I $checker $homeDir $Package.InstallLocation
    if ($LASTEXITCODE -ne 0) { return [pscustomobject]@{ state = 'checker_failed' } }
    $output | ConvertFrom-Json
}

function Show-CodexRuntimeReport($Report, $Package) {
    if ($Package) { Write-Host "Registered Codex desktop version: $($Package.Version)" }
    foreach ($name in @('node_repl', 'cua_repl')) {
        $server = $Report.$name
        if (!$server) { continue }
        Write-Host "$name - $($server.state)"
        if ($server.command) { Write-Host "  $($server.command)" }
        if ($server.missing.Count) { Write-Host "  Missing paths: $($server.missing -join ', ')" }
        if ($server.old_package.Count) { Write-Host "  Older package references: $($server.old_package -join ', ')" }
    }
    if ($Report.state -eq 'ready') {
        Write-Host 'The configured runtime files are present. Start a new local task and select @Computer or @Browser to verify tool access.'
    } elseif ($Report.state -eq 'stale') {
        Write-Warning 'Codex references an older or missing runtime. Fully quit the desktop app, then run this check with -Repair to reopen it.'
    } elseif ($Report.state -eq 'not_registered') {
        Write-Warning 'Codex desktop is not registered in this account. Sign in to Windows as the account that uses it and open ChatGPT from Start.'
    } else {
        Write-Host 'Computer Use may require initialization or approval in the desktop app. Check Settings > Computer Use, then open a new local task.'
    }
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run the Codex runtime check without elevation.' }
$package = Get-AppxPackage -Name OpenAI.Codex -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
if (!$package) { $report = [pscustomobject]@{ state = 'not_registered' } }
else { $report = Get-CodexRuntimeReport $package }

if ($Repair -and $report.state -eq 'stale') {
    $running = @(Get-Process -Name ChatGPT,Codex -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$($package.InstallLocation)\app\*" })
    if (!$running.Count) {
        $startApp = Get-StartApps | Where-Object AppID -eq ($package.PackageFamilyName + '!App') | Select-Object -First 1
        if ($startApp) {
            Write-Host 'Opening the registered desktop app to refresh the managed runtime configuration...'
            Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "shell:AppsFolder\$($startApp.AppID)"
            $deadline = (Get-Date).AddSeconds(45)
            do {
                Start-Sleep -Seconds 3
                $report = Get-CodexRuntimeReport $package
            } until ($report.state -eq 'ready' -or (Get-Date) -ge $deadline)
        }
    }
}

if ($Repair) {
    $logDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'DevTools'
    if (!(Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Add-Content -LiteralPath (Join-Path $logDir 'Codex-runtime-check.log') -Encoding UTF8 -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') Codex runtime check: $($report.state)"
}
if ($PassThru) { return $report }
Show-CodexRuntimeReport $report $package
if ($report.state -eq 'stale') { exit 1 }
