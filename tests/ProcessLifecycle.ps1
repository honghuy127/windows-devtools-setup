#Requires -Version 5.1
# Cross-process integration checks. No installer calls, registry writes or network requests.
[CmdletBinding()]
param([ValidateSet('Parent','Contender','Interrupt','Retry')][string]$Mode = 'Parent',
      [string]$Fixture)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repo 'DevTools.State.psm1') -Force

function Assert-Condition([bool]$Condition, [string]$Label) {
    if (!$Condition) { throw "Failed: $Label" }
    Write-Host "PASS $Label"
}

if ($Mode -ne 'Parent') {
    if ($Mode -eq 'Contender') {
        try { $lock = Enter-DevToolsLock }
        catch {
            if ($_.Exception.Message -like '*Another DevTools maintenance operation*') { exit 23 }
            throw
        }
        Exit-DevToolsLock $lock
        throw 'Concurrent maintenance was permitted.'
    }
    $lock = Enter-DevToolsLock
    try {
        $options = [ordered]@{ Settings = @('Development'); IncludeExisting = $false }
        $op = Start-DevToolsOperation $Fixture Uninstall @('Development','Documents') $options
        if (!$op) { throw 'Could not start the requested operation.' }
        if ($Mode -eq 'Interrupt') {
            $op.Completed += 'Development'
            Save-DevToolsOperation $Fixture $op Documents
            # Exit without finalizing the report, as after an interrupted vendor operation.
            exit 42
        }
        Assert-Condition ($op.Attempt -eq 2) 'retry survives process exit'
        Assert-Condition ($op.Completed.Count -eq 1 -and $op.Completed[0] -eq 'Development') 'completed family survives reload'
        Assert-Condition ($op.Step -eq 'Documents') 'pending family survives reload'
        $op.Completed += 'Documents'
        Save-DevToolsOperation $Fixture $op Finish Completed
    } finally { Exit-DevToolsLock $lock }
    exit 0
}

$engine = (Get-Process -Id $PID).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ('DevTools process test ' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work -ErrorAction Stop | Out-Null
try {
    $lock = Enter-DevToolsLock
    try {
        & $engine -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Mode Contender
        Assert-Condition ($LASTEXITCODE -eq 23) 'second process excluded'
    } finally { Exit-DevToolsLock $lock }
    & $engine -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Mode Interrupt -Fixture $work
    Assert-Condition ($LASTEXITCODE -eq 42) 'interruption after checkpoint'
    $file = Join-Path $work '.operation.json'
    $before = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    $hash = (Get-FileHash -LiteralPath $file).Hash
    $conflict = Start-DevToolsOperation $work Install @('AgentEnv') @{}
    Assert-Condition (!$conflict -and (Get-FileHash -LiteralPath $file).Hash -eq $hash) 'conflict leaves journal untouched'
    & $engine -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Mode Retry -Fixture $work
    Assert-Condition ($LASTEXITCODE -eq 0) 'retry completed in a new process'
    $after = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Condition ($after.Id -eq $before.Id -and $after.Status -eq 'Completed') 'operation identity retained'
    Assert-Condition (($after.Completed -join ',') -eq 'Development,Documents') 'each family completed once'
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
