#Requires -Version 5.1
# Only the non-elevated user helper calls these routines. Keep desktop apps,
# account data, the Codex app-server daemon and shared PATH entries intact.
function Assert-CliFileIdle([string]$Path) {
    try { [IO.File]::Open($Path, 'Open', 'ReadWrite', 'None').Dispose() }
    catch { throw "Close CLI sessions and check access before retrying: $Path" }
}

function Remove-ClaudeStandalone($HomeDir) {
    $files = @()
    $launcher = Get-DevToolsChildPath $HomeDir '.local\bin\claude.exe'
    if (Test-Path -LiteralPath $launcher) { $files += $launcher }
    $versions = Get-DevToolsChildPath $HomeDir '.local\share\claude\versions'
    if (Test-Path -LiteralPath $versions -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $versions -File -Force) {
            if ($file.Name -match '^\d+\.\d+\.\d+(\.exe)?$') {
                $files += Get-DevToolsChildPath $versions $file.Name
            }
        }
    }
    foreach ($path in $files) {
        if ([Diagnostics.FileVersionInfo]::GetVersionInfo($path).ProductName -ne 'Claude Code') {
            throw "Unrecognized Claude Code binary: $path"
        }
        Assert-CliFileIdle $path
    }
    foreach ($path in $files) { [IO.File]::Delete($path) }
    if ($files.Count) { 'Removed native Claude Code binaries.' }
}

function Remove-CodexStandalone($HomeDir, $LocalDir) {
    $root = Get-DevToolsChildPath $HomeDir '.codex\packages\standalone'
    $parent = Get-DevToolsChildPath $LocalDir 'Programs\OpenAI\Codex'
    $visible = Join-Path $parent 'bin'
    $current = Join-Path $root 'current'
    $releases = Get-DevToolsChildPath $root 'releases'
    $targets = @()
    if (Test-Path -LiteralPath $releases -PathType Container) {
        foreach ($dir in Get-ChildItem -LiteralPath $releases -Directory -Force) {
            if ($dir.Name -notmatch '^\d+\.\d+\.\d+-(x86_64|aarch64)-pc-windows-msvc$') { continue }
            $release = Get-DevToolsChildPath $releases $dir.Name
            $manifest = Get-DevToolsChildPath $release 'codex-package.json'
            $package = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($package.variant -ne 'codex' -or $package.entrypoint -ne 'bin/codex.exe' -or
                "$($package.version)-$($package.target)" -ne $dir.Name) { throw "Unexpected Codex package: $release" }
            Assert-CliFileIdle (Get-DevToolsChildPath $release 'bin\codex.exe')
            $targets += $release
        }
    }
    # Validate both junctions before unlinking either. Never recurse through a junction.
    $links = @()
    foreach ($path in @($visible, $current)) {
        if (!(Test-Path -LiteralPath $path)) { continue }
        $link = Get-Item -LiteralPath $path -Force
        $expected = if ($path -eq $visible) { Join-Path $current 'bin' } else { $targets }
        if (!$targets.Count -or $link.LinkType -ne 'Junction' -or $link.Target.Count -ne 1 -or
            @($link.Target)[0] -notin @($expected)) { throw "Inspect unexpected Codex installation: $path" }
        $links += $path
    }
    foreach ($path in $links) { [IO.Directory]::Delete($path, $false) }
    foreach ($path in $targets) { Remove-DevToolsDirectory $releases (Split-Path $path -Leaf) }
    if ($targets.Count) { 'Removed standalone Codex CLI releases.' }
}

function Remove-DevToolsUserCli([ValidateSet('ClaudeCLI','CodexCLI')][string]$Family) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'CLI removal requires a normal user session.' }
    $userDir = [Environment]::GetFolderPath('UserProfile')
    $localDir = [Environment]::GetFolderPath('LocalApplicationData')
    $roamingDir = [Environment]::GetFolderPath('ApplicationData')
    if (!$userDir -or !$localDir -or !$roamingDir) { throw 'User profile is unavailable.' }
    $results = @(
        if ($Family -eq 'ClaudeCLI') {
            Remove-ClaudeStandalone $userDir
        } else {
            Remove-CodexStandalone $userDir $localDir
        }
        Remove-CliNpmPackage $Family $roamingDir
    )
    if (!$results.Count) { "No supported installation found for $Family. Check custom paths and other package managers." }
    $results
}

function Remove-CliNpmPackage($Family, $RoamingDir) {
    $package = if ($Family -eq 'ClaudeCLI') { '@anthropic-ai/claude-code' } else { '@openai/codex' }
    $prefix = Get-DevToolsChildPath $RoamingDir 'npm'
    $manifest = Get-DevToolsChildPath $prefix "node_modules\$package\package.json"
    if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { return }
    if ((Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json).name -ne $package) {
        throw "Unexpected npm package at $manifest"
    }
    $npm = Get-Command npm.cmd -CommandType Application -ErrorAction Stop
    & $npm.Source uninstall --global --prefix $prefix --ignore-scripts --no-audit --no-fund $package | Out-Null
    if ($LASTEXITCODE -ne 0 -or (Test-Path -LiteralPath $manifest)) { throw "npm failed to remove $package." }
    "Removed $package from $prefix."
}
