#Requires -Version 5.1
function Invoke-DevToolsCommand([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed (exit $LASTEXITCODE)" }
}
function Get-DevToolsOutput([string]$Exe, [string[]]$Arguments) {
    # PS 5.1 turns redirected stderr lines into errors, which 'Stop' would make fatal; rely on the exit code.
    $ErrorActionPreference = 'Continue'
    $out = (& $Exe @Arguments 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed (exit $LASTEXITCODE): $out" }
    $out
}

function Set-DevToolsEnvironmentValue([string]$Name, $Value, [EnvironmentVariableTarget]$Target) {
    # PowerShell binds $null to an empty .NET string. Newer runtimes retain empty variables.
    if ($null -eq $Value) {
        [Environment]::SetEnvironmentVariable($Name, [NullString]::Value, $Target)
    } else {
        [Environment]::SetEnvironmentVariable($Name, $Value, $Target)
    }
}

function Set-DevToolsVariable([string]$Name, [string]$Value) {
    $family = switch ($Name) {
        'AGY_CLI_DISABLE_AUTO_UPDATE' { 'AntigravityCLI' }
        'DEVTOOLS_AGENT_PYTHON' { 'AgentEnv' }
        default { 'SharedCore' }
    }
    Set-DevToolsSetting $family $Name $Value {
        [Environment]::GetEnvironmentVariable($Name, 'Machine')
    } { param($v) Set-DevToolsEnvironmentValue $Name $v Machine }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
}

function Restore-DevToolsVariable([string]$Name) {
    Restore-DevToolsSetting $Name { [Environment]::GetEnvironmentVariable($Name, 'Machine') } {
        param($v)
        Set-DevToolsEnvironmentValue $Name $v Machine
        Set-DevToolsEnvironmentValue $Name $v Process
    }
}

function Get-DevToolsPath([string]$Raw, [string]$Dir, [string]$Before, [bool]$Present) {
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($p in $Raw.Split(';')) {
        if ($p -and $p.TrimEnd('\') -ine $Dir.TrimEnd('\')) { $parts.Add($p) }
    }
    if ($Present) {
        $i = 0
        while ($i -lt $parts.Count -and $parts[$i].TrimEnd('\') -ine $Before.TrimEnd('\')) { $i++ }
        $parts.Insert($i, $Dir)
    }
    return $parts -join ';'
}

function Get-DevToolsCacheMap($Root) {
    $cache = Join-Path $Root 'cache'
    [ordered]@{
        UV_CACHE_DIR = Join-Path $cache 'uv'
        HF_HUB_CACHE = Join-Path $cache 'huggingface'
        HF_XET_CACHE = Join-Path $cache 'huggingface-xet'
        TORCH_HOME = Join-Path $cache 'torch'
        PLAYWRIGHT_BROWSERS_PATH = Join-Path $cache 'playwright'
    }
}
