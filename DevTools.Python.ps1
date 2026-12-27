#Requires -Version 5.1
function Get-DevToolsPythonDetails([string]$Exe) {
    Get-DevToolsOutput $Exe @('-I', '-c', "import sys; print('.'.join(map(str,sys.version_info[:3]))); print(sys.base_prefix)")
}

function Test-DevToolsAgentCurrent($uv, $agentPy, [string[]]$SyncArgs) {
    if (!(Test-Path -LiteralPath $agentPy -PathType Leaf)) { return $false }
    # --check compares the real environment against uv.lock without modifying it.
    $ErrorActionPreference = 'Continue'
    $checkArgs = $SyncArgs + '--check'
    $null = & $uv @checkArgs 2>&1
    return ($LASTEXITCODE -eq 0)
}
function Test-DevToolsBrowserCache($envDir, $agentPy, [string]$Browsers) {
    # A Playwright installation must be registered in the cache so its browser revisions are retained.
    $driver = Join-Path $envDir 'Lib\site-packages\playwright\driver\package'
    $links = Join-Path $Browsers '.links'
    $registered = @(Get-ChildItem -LiteralPath $links -File -ErrorAction SilentlyContinue | Where-Object {
            $path = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $path -and $path.Trim() -ieq $driver
        })
    if (!$registered.Count) { return $false }

    # Ask this exact Playwright release which Chromium, headless shell and support binaries it needs.
    $ErrorActionPreference = 'Continue'
    $plan = (& $agentPy -I -m playwright install --dry-run chromium 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { return $false }
    $locations = [regex]::Matches($plan, '(?m)^[ \t]*Install location:[ \t]*(?<path>[^\r\n]+)')
    if (!$locations.Count) { return $false }
    foreach ($location in $locations) {
        $dir = $location.Groups['path'].Value.Trim()
        if ($dir -eq '<system>' -or !(Test-Path -LiteralPath (Join-Path $dir 'INSTALLATION_COMPLETE') -PathType Leaf)) { return $false }
    }
    return $true
}
function Assert-DevToolsDirectory([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe directory: $Path" }
    }
}
