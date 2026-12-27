#Requires -Version 5.1
[CmdletBinding()]
param([string]$ReportDirectory)
$ErrorActionPreference = 'Stop'
$engine = (Get-Process -Id $PID).Path
$version = $PSVersionTable.PSVersion.ToString()
$results = foreach ($suite in 'Regression','ProcessLifecycle','Contracts') {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $scriptPath = Join-Path $PSScriptRoot "$suite.ps1"
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(& $engine -NoProfile -ExecutionPolicy Bypass -File $scriptPath 2>&1)
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = 'Stop' }
    $timer.Stop()
    $checks = @($output | Where-Object { $_ -like 'PASS *' } | ForEach-Object { $_.ToString().Substring(5) })
    $ok = $code -eq 0 -and $checks.Count -gt 0
    if (!$ok) { $output | ForEach-Object { Write-Host $_ } }
    Write-Host "$suite (PowerShell $version) passed $($checks.Count) checks, exit $code"
    [pscustomobject]@{
        Suite = $suite; Success = $ok; ExitCode = $code; ElapsedMs = $timer.ElapsedMilliseconds
        Passed = $checks.Count; Checks = $checks
    }
}
if ($ReportDirectory) {
    if (!(Test-Path -LiteralPath $ReportDirectory)) { New-Item -ItemType Directory -Path $ReportDirectory -Force | Out-Null }
    $report = [ordered]@{ Revision = $env:GITHUB_SHA; PowerShell = $version; Results = @($results) }
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ReportDirectory "tests-$version.json") -Encoding UTF8
}
if ($results | Where-Object { !$_.Success }) { throw 'Offline checks failed. Review the suite output above.' }
