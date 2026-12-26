#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
Distributes agent-instructions.md as a managed BEGIN/END block while preserving personal text.
Run as administrator from C:\DevTools\setup, normally through Install-DevTools.ps1.

Claude Code always receives its machine-wide C:\Program Files\ClaudeCode\CLAUDE.md block.
Codex receives AGENTS.md (or a non-empty AGENTS.override.md) in existing .codex profiles.
Antigravity App and CLI receive .gemini\GEMINI.md in existing profiles.
-Users limits the per-user changes to named accounts and creates their configuration folders if needed.
Rerun for profiles created later. -Remove removes the managed block from the selected files.
Use Uninstall-DevTools.ps1 -Components AgentInstructions for the full removal workflow.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Remove',
    Justification = 'Used inside Update-Block via script scope.')]
[CmdletBinding()]
param(
    [string[]]$Users = @(),
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'DevTools.State.psm1')

$source = Join-Path $PSScriptRoot 'agent-instructions.md'
$begin = '<!-- BEGIN DevTools shared environment (managed by C:\DevTools\setup\Install-AgentInstructions.ps1; edit agent-instructions.md there) -->'
$end = '<!-- END DevTools shared environment -->'

$scriptLock = Enter-DevToolsLock
try {
if ($PSScriptRoot -ine 'C:\DevTools\setup') { throw "Run this script from C:\DevTools\setup, not from $PSScriptRoot." }
$body = ([IO.File]::ReadAllText($source, [Text.Encoding]::UTF8)).Trim()
$utf8 = [Text.UTF8Encoding]::new($false)

function Update-Block([string]$Path) {
    $dir = Split-Path $Path -Parent
    $old = ''
    if (Test-Path -LiteralPath $Path) { $old = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) }
    elseif ($Remove) { return }
    $rest = Get-DevToolsPersonalText $old $begin $end
    if ($Remove) { $new = $rest }
    else {
        $block = "$begin`r`n$body`r`n$end"
        # Shared-environment block goes FIRST; the user's own text follows (read later = higher priority).
        $new = if ($rest) { "$block`r`n`r`n$rest" } else { "$block`r`n" }
    }
    if ($new -ceq $old) { Write-Host "unchanged  $Path"; return }
    if (!(Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ($old) { Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force }
    [IO.File]::WriteAllText($Path, $new, $utf8)
    Write-Host ("{0}  {1}" -f $(if ($Remove) { 'removed' } else { 'updated' }), $Path)
}

# Claude Code - managed policy (all users). Admin-managed folder.
$claudeDir = Join-Path $env:ProgramFiles 'ClaudeCode'
if (Test-Path -LiteralPath $claudeDir) {
    if ((Get-Item -LiteralPath $claudeDir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unsafe directory: $claudeDir" }
}
Update-Block (Join-Path $claudeDir 'CLAUDE.md')

# Codex - per user. Profiles from ProfileList by SID (never guess C:\Users\<name>).
function Get-UserProfile {
    Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' | ForEach-Object {
        $sid = $_.PSChildName
        if ($sid -notmatch '^S-1-(5-21|12-1)-') { return }   # local/domain/Azure AD users; skip SYSTEM & services
        $path = [Environment]::ExpandEnvironmentVariables([string](Get-ItemProperty -LiteralPath $_.PSPath).ProfileImagePath)
        if (!$path -or !(Test-Path -LiteralPath $path)) { return }
        $name = try { ([System.Security.Principal.SecurityIdentifier]$sid).Translate([System.Security.Principal.NTAccount]).Value } catch { $sid }
        [pscustomobject]@{ Sid = $sid; Name = $name; Path = $path }
    }
}
$profiles = @(Get-UserProfile)
if ($Users.Count) {
    $targets = @(foreach ($u in $Users) {
            $match = @($profiles | Where-Object { $_.Name -ieq $u -or ($_.Name -split '\\')[-1] -ieq $u -or $_.Sid -eq $u })
            if ($match.Count) { $match } else { Write-Warning "No profile for '$u' (never signed in?); skipped." }
        })
} else {
    $targets = $profiles
}
$codexTargets = @($targets | Where-Object { $Users.Count -or (Test-Path -LiteralPath (Join-Path $_.Path '.codex') -ErrorAction SilentlyContinue) })
if (!$codexTargets.Count) { Write-Host 'No matching user profile has a .codex folder yet; Codex AGENTS.md skipped (rerun later or pass -Users).' }
foreach ($p in $codexTargets) {
    $codexHome = Join-Path $p.Path '.codex'
    $override = Join-Path $codexHome 'AGENTS.override.md'
    $target = Join-Path $codexHome 'AGENTS.md'
    if ((Test-Path -LiteralPath $override) -and ((Get-Item -LiteralPath $override).Length -gt 0)) { $target = $override }
    Update-Block $target
}

# Antigravity App and CLI share the global GEMINI.md file.
foreach ($p in $targets) {
    $geminiDir = Join-Path $p.Path '.gemini'
    $target = Join-Path $geminiDir 'GEMINI.md'
    $linked = @($p.Path, $geminiDir, $target, "$target.bak") | Where-Object {
        (Test-Path -LiteralPath $_) -and ((Get-Item -LiteralPath $_ -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)
    }
    if ($linked) { Write-Warning "Skipping linked Antigravity instructions path: $($linked -join ', ')"; continue }
    Update-Block $target
}
$stateFile = 'C:\DevTools\.devtools-managed'
if ((Test-Path -LiteralPath $stateFile) -and (!$Remove -or !$Users.Count)) {
    $state = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $state | Add-Member -NotePropertyName AgentInstructions -NotePropertyValue (!$Remove) -Force
    Write-DevToolsState $stateFile $state
}
if (!$Remove -and !$Users.Count) {
    . (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')
    Clear-DevToolsUserRemovals @('AgentInstructions')
}
Write-Host 'Done. New Claude Code / Codex / Antigravity sessions pick this up automatically (restart running sessions).'
} finally { Exit-DevToolsLock $scriptLock }
