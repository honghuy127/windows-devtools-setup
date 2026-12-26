#Requires -Version 5.1
. (Join-Path $PSScriptRoot 'DevTools.Lifecycle.ps1')
. (Join-Path $PSScriptRoot 'DevTools.Settings.ps1')
$script:journalFile = 'C:\DevTools\.settings.json'
function Write-DevToolsState($Path, $Data) {
    $tmp = "$Path.$([guid]::NewGuid()).tmp"
    try {
        ConvertTo-Json -InputObject $Data -Depth 10 | Set-Content -LiteralPath $tmp -Encoding UTF8
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, "$tmp.bak") }
        else { [IO.File]::Move($tmp, $Path) }
    } finally { Remove-Item -LiteralPath $tmp, "$tmp.bak" -ErrorAction SilentlyContinue }
}

function Test-DevToolsCompiler([switch]$Compile) {
    $locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (!(Test-Path -LiteralPath $locator)) { return $false }
    $instance = & $locator -latest -products Microsoft.VisualStudio.Product.BuildTools -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.Component.MSBuild -property installationPath
    if (!$instance) { return $false }
    $devcmd = Join-Path $instance 'Common7\Tools\VsDevCmd.bat'
    if (!(Test-Path -LiteralPath $devcmd)) { return $false }
    if (!$Compile) { return $true }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('devtools-cpp-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $work | Out-Null
    Push-Location -LiteralPath $work
    try {
        Set-Content -LiteralPath 'probe.cpp' -Encoding ASCII -Value @('#include <windows.h>', 'int main() { return 0; }')
        $command = 'call "{0}" -no_logo && msbuild -version && cl /nologo probe.cpp' -f $devcmd
        & $env:ComSpec /d /c $command | Out-Host
        return ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath 'probe.exe'))
    } finally {
        Pop-Location
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}

function Get-DevToolsPersonalText([string]$Text, [string]$Begin, [string]$End) {
    # Consume the separator inserted by Update-Block, never trim the user's text.
    $pattern = '(?s)' + [regex]::Escape($Begin) + '.*?' + [regex]::Escape($End) + '(?:\r?\n\r?\n|\r?\n\z)?'
    return [regex]::Replace($Text, $pattern, '')
}

function Get-DevToolsRemovalIds($Ids, $Owned, [bool]$IncludeExisting) {
    foreach ($id in $Ids) {
        if ($IncludeExisting -or $Owned -contains $id) { $id }
        else { Write-Host "Keeping $id (no record of installation by DevTools)." }
    }
}

function Get-DevToolsJournal {
    $file = $script:journalFile
    if (Test-Path -LiteralPath $file) {
        $journal = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($journal.Version -ne 1) { throw 'Unsupported DevTools settings journal.' }
        return $journal
    }
    return [pscustomobject]@{ Version = 1; Entries = @() }
}

function Set-DevToolsSetting($Family, $Name, $Value, [scriptblock]$Read, [scriptblock]$Write) {
    $journal = Get-DevToolsJournal
    $current = & $Read
    if ($current -ceq $Value) { return }
    $entry = $journal.Entries | Where-Object Name -eq $Name
    if (!$entry) {
        $entry = [pscustomobject]@{ Family = $Family; Name = $Name; Original = $current; Applied = $Value }
        $journal.Entries = @($journal.Entries) + $entry
    } elseif ($current -cne $entry.Applied -and $current -cne $entry.Original) {
        Write-Warning "Keeping administrator change to $Name."
        return
    }
    $priorApplied = $entry.Applied
    $entry.Applied = $Value
    Write-DevToolsState $script:journalFile $journal
    try { & $Write $Value }
    catch {
        $problem = $_
        try {
            if ((& $Read) -ceq $Value) { & $Write $current }
            if ((& $Read) -ceq $current) {
                $entry.Applied = $priorApplied
                if ($current -ceq $entry.Original) {
                    $journal.Entries = @($journal.Entries | Where-Object Name -ne $Name)
                }
                Write-DevToolsState $script:journalFile $journal
            }
        } catch { Write-Warning "Could not reverse $Name. The journal was retained for recovery." }
        throw $problem
    }
}

function Restore-DevToolsSetting($Name, [scriptblock]$Read, [scriptblock]$Write) {
    $journal = Get-DevToolsJournal
    $entry = $journal.Entries | Where-Object Name -eq $Name
    if (!$entry) { return }
    if ((& $Read) -ceq $entry.Applied) { & $Write $entry.Original }
    else { Write-Warning "Keeping changed setting $Name." }
    $journal.Entries = @($journal.Entries | Where-Object Name -ne $Name)
    Write-DevToolsState $script:journalFile $journal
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

function Update-DevToolsPolicy([switch]$Restore) {
    $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\VSCode'
    if (!((Get-DevToolsJournal).Entries | Where-Object Name -eq 'VSCode.UpdateMode')) {
        Update-DevToolsRegistry Development $policy UpdateMode String none -Restore:$Restore
        return
    }
    # Preserve compatibility with the string-only v2 journal.
    $read = { (Get-ItemProperty -LiteralPath $policy -Name UpdateMode -ErrorAction SilentlyContinue).UpdateMode }
    $write = {
        param($v)
        if ($null -eq $v) { Remove-ItemProperty -LiteralPath $policy -Name UpdateMode }
        else {
            if (!(Test-Path -LiteralPath $policy)) { New-Item -Path $policy -Force | Out-Null }
            New-ItemProperty -LiteralPath $policy -Name UpdateMode -PropertyType String -Value $v -Force | Out-Null
        }
    }
    if ($Restore) { Restore-DevToolsSetting 'VSCode.UpdateMode' $read $write }
    else { Set-DevToolsSetting Development 'VSCode.UpdateMode' 'none' $read $write }
}

function Update-DevToolsGit($Exe, $Key, $Desired, [switch]$Restore) {
    $read = {
        $values = @(& $Exe config --system --get-all $Key)
        if ($LASTEXITCODE -notin 0,1) { throw "Cannot read Git $Key" }
        if ($values.Count -gt 1) { return 'Multi:' + (ConvertTo-Json -InputObject $values -Compress) }
        if ($values.Count) { $values[0] }
    }
    $write = {
        param($v)
        if ($null -eq $v) { & $Exe config --system --unset $Key }
        elseif ($v.StartsWith('Multi:')) {
            $items = $v.Substring(6) | ConvertFrom-Json
            & $Exe config --system --replace-all $Key $items[0]
            foreach ($item in ($items | Select-Object -Skip 1)) {
                if ($LASTEXITCODE) { throw "Cannot restore Git $Key" }
                & $Exe config --system --add $Key $item
            }
        } else { & $Exe config --system --replace-all $Key $v }
        if ($LASTEXITCODE) { throw "Cannot update Git $Key" }
    }
    if ($Restore) { Restore-DevToolsSetting "Git.$Key" $read $write }
    else { Set-DevToolsSetting Development "Git.$Key" $Desired $read $write }
}

function Update-DevToolsDocumentPath($Dir, [switch]$Restore) {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    try {
        $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $read = {
            foreach ($part in $raw.Split(';')) {
                if ([Environment]::ExpandEnvironmentVariables($part).TrimEnd('\') -ieq $Dir) { return $true }
            }
            return $false
        }
        $write = {
            param($v)
            $updated = Get-DevToolsPath $raw $Dir '' $v
            $key.SetValue('Path', $updated, [Microsoft.Win32.RegistryValueKind]::ExpandString)
        }
        if ($Restore) { Restore-DevToolsSetting "Path.$Dir" $read $write }
        else { Set-DevToolsSetting Documents "Path.$Dir" $true $read $write }
    } finally { $key.Close() }
}

function Get-DevToolsCompletedFamilies($Requested, $Failed) {
    $Requested | Where-Object { $_ -and $_ -notin $Failed } | Sort-Object -Unique
}

Export-ModuleMember -Function *-DevTools*
