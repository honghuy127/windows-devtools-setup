#Requires -Version 5.1
# Machine-changing tests. Only the manual disposable Windows workflow may run these.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Private','Restricted','Shared')][string]$ProfileName)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$root = 'C:\DevTools'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:HOSTED_ENVIRONMENT -ne 'github-hosted' -or
    $env:GITHUB_EVENT_NAME -ne 'workflow_dispatch' -or $env:GITHUB_REF -ne 'refs/heads/main' -or
    $env:GITHUB_WORKFLOW -ne 'Disposable Windows lifecycle' -or $env:RUNNER_OS -ne 'Windows' -or
    $env:GITHUB_WORKSPACE -ine $repo -or !$env:RUNNER_TEMP) {
    throw 'Refusing machine changes outside the manual GitHub-hosted Windows lifecycle workflow.'
}
if (Test-Path -LiteralPath $root) { throw 'The runner must have no existing DevTools root.' }
if (Test-Path -LiteralPath (Join-Path $env:APPDATA 'uv\uv.toml')) { throw 'Existing uv configuration detected.' }
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This runner cannot perform machine setup.'
}

$engine = (Get-Process -Id $PID).Path
$reports = Join-Path $env:RUNNER_TEMP 'devtools-lifecycle'
New-Item -ItemType Directory -Path $reports | Out-Null
$marker = Join-Path $root '.devtools-managed'
$journal = Join-Path $root '.operation.json'
$group = 'DevTools-Test-' + $env:GITHUB_RUN_ID
$checks = [Collections.Generic.List[string]]::new()
$stage = 'preflight'

function Confirm-Test([bool]$Condition, [string]$Label) {
    if (!$Condition) { throw "Failed during $stage - $Label" }
    $checks.Add("$stage - $Label")
    Write-Host "PASS $stage - $Label"
}

function Read-Report($Path) {
    Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Get-MachineSnapshot {
    $names = @('Path','UV_PYTHON_INSTALL_DIR','UV_PYTHON_BIN_DIR','UV_PYTHON_DOWNLOADS',
        'UV_LINK_MODE','PIP_REQUIRE_VIRTUALENV','PYTHONUTF8','UV_CACHE_DIR','HF_HUB_CACHE',
        'HF_XET_CACHE','TORCH_HOME','PLAYWRIGHT_BROWSERS_PATH','DEVTOOLS_AGENT_PYTHON')
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment')
    $snapshot = [ordered]@{}
    try {
        foreach ($name in $names) {
            $snapshot[$name] = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } finally { $key.Close() }
    $snapshot.LongPathsEnabled = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem').LongPathsEnabled
    return $snapshot
}

function Invoke-Kit([string]$Script, [string[]]$Arguments) {
    Write-Host "Running $stage"
    & $engine -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $repo $Script) @Arguments
    $code = $LASTEXITCODE
    Confirm-Test ($code -eq 0) "$Script returned $code"
    if (Test-Path -LiteralPath $journal) {
        Copy-Item -LiteralPath $journal -Destination (Join-Path $reports "$stage.json")
        Confirm-Test ((Read-Report $journal).Status -eq 'Completed') 'completed operation'
    } else { throw "No operation report for $stage" }
}

function Confirm-Core {
    $state = Read-Report $marker
    Confirm-Test ($state.SchemaVersion -eq 3 -and $state.CoreInstalled) 'current core marker'
    Confirm-Test (!$state.ToolFamilies.Count -and !$state.FailedFamilies.Count) 'no extra WinGet families'
    Confirm-Test ($state.ShareCaches -eq ($ProfileName -ne 'Private')) 'cache mode'
    Confirm-Test (Test-Path -LiteralPath "$root\setup\DevTools.Lifecycle.ps1") 'installed kit contains lifecycle helpers'
    $actual = & "$root\bin\python.exe" -I --version
    Confirm-Test ($LASTEXITCODE -eq 0 -and $actual -eq "Python $($state.PythonVersion)") 'interpreter matches marker'
    $snapshot = Get-MachineSnapshot
    Confirm-Test (@($snapshot.Path.Split(';') | Where-Object { $_ -ieq "$root\bin" }).Count -eq 1) 'single managed bin entry'
    if ($ProfileName -eq 'Private') {
        Confirm-Test ($snapshot.UV_CACHE_DIR -ceq $baseline.UV_CACHE_DIR) 'private cache preserved'
    } else {
        Confirm-Test ($snapshot.UV_CACHE_DIR -eq "$root\cache\uv") 'shared cache configured'
        $members = @(Get-LocalGroupMember -Group $group | ForEach-Object { $_.SID.Value })
        if ($ProfileName -eq 'Restricted') {
            Confirm-Test ($members -contains $identity.User.Value -and $members -notcontains 'S-1-5-11') 'explicit writers only'
        } else { Confirm-Test ($members -contains 'S-1-5-11') 'shared writers' }
    }
}

try {
    $baseline = Get-MachineSnapshot
    Confirm-Test (!(Get-LocalGroup -Name $group -ErrorAction SilentlyContinue)) 'new writers group name'
    $install = @('-NonInteractive','-NoDeveloperMode','-SkipExtras','-SkipAgentEnv','-SkipAgentInstructions','-SkipDesktopApps')
    if ($ProfileName -eq 'Private') { $install += '-PrivateCaches' }
    else { $install += @('-WritersGroup', $group) }
    if ($ProfileName -eq 'Restricted') { $install += @('-Writers','Members','-WriterMembers',$identity.User.Value) }

    $stage = 'fresh'
    Invoke-Kit Install-DevTools.ps1 $install
    Confirm-Core
    $stage = 'repeat'
    Invoke-Kit Install-DevTools.ps1 $install
    Confirm-Core

    # Model an interruption just before the final report write, without killing an installer.
    $stage = 'resume'
    $checkpoint = Read-Report $journal
    $checkpoint.Status = 'Running'
    $checkpoint.Step = 'SharedCore'
    $checkpoint | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $journal -Encoding UTF8
    Invoke-Kit Install-DevTools.ps1 $install
    $retry = Read-Report $journal
    Confirm-Test ($retry.Id -eq $checkpoint.Id -and $retry.Attempt -eq 2) 'same operation resumed'
    Confirm-Core

    $stage = 'legacy'
    $legacy = Read-Report $marker
    $legacy.SchemaVersion = 2
    $legacy.PSObject.Properties.Remove('AdoptedPackages')
    $legacy | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $marker -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $marker).Hash
    Invoke-Kit Install-DevTools.ps1 $install
    Confirm-Test ((Get-FileHash -LiteralPath "$marker.before-v3").Hash -eq $hash) 'legacy marker backed up byte-for-byte'
    Confirm-Core

    if ($ProfileName -eq 'Private') {
        $stage = 'agent'
        Invoke-Kit Install-DevTools.ps1 @('-Components','AgentEnv','-NoDeveloperMode')
        Confirm-Test ((Read-Report $marker).AgentEnvInstalled -and (Test-Path -LiteralPath "$root\envs\agent\Scripts\python.exe")) 'agent environment installed'
        $stage = 'selective'
        Invoke-Kit Uninstall-DevTools.ps1 @('-Components','AgentEnv','-NonInteractive')
        Confirm-Test (!(Test-Path -LiteralPath "$root\envs\agent")) 'agent environment removed'
        Confirm-Core
    }

    $remove = @('-NonInteractive','-Components','SharedCore','-RemoveSettings','-DeferUserRemoval')
    $stage = 'preview'
    $hash = (Get-FileHash -LiteralPath $marker).Hash
    $journalHash = (Get-FileHash -LiteralPath $journal).Hash
    Invoke-Kit Uninstall-DevTools.ps1 ($remove + '-WhatIf')
    Confirm-Test ((Get-FileHash -LiteralPath $marker).Hash -eq $hash -and (Get-FileHash -LiteralPath $journal).Hash -eq $journalHash) 'preview made no state changes'
    $stage = 'remove'
    Invoke-Kit Uninstall-DevTools.ps1 $remove
    $queue = Read-Report "$root\.user-uninstall.json"
    $pending = @($queue.Operations | Where-Object { $_.Family -eq 'SharedCore' -and $_.RemoveSettings -and $_.Sids -contains $identity.User.Value })
    Confirm-Test ($pending.Count -eq 1) 'core settings cleanup queued once for sign-in'
    Confirm-Test (!(Read-Report $marker).CoreInstalled -and !(Test-Path -LiteralPath "$root\bin\uv.exe")) 'core removed'
    Confirm-Test ((Test-Path -LiteralPath "$root\models") -and (Test-Path -LiteralPath "$root\cache")) 'cache and model directories retained'
    Confirm-Test (!(Get-LocalGroup -Name $group -ErrorAction SilentlyContinue)) 'no test group left'
    $restored = Get-MachineSnapshot
    foreach ($name in $baseline.Keys) {
        Confirm-Test ([object]::Equals($baseline[$name], $restored[$name])) "restored $name"
    }
    $stage = 'reinstall'
    Invoke-Kit Install-DevTools.ps1 $install
    Confirm-Core
    Confirm-Test (!(Test-Path -LiteralPath "$root\.user-uninstall.json")) 'pending core removal cancelled'
    $stage = 'complete'
} finally {
    [ordered]@{
        Profile = $ProfileName; Engine = $PSVersionTable.PSVersion.ToString()
        Revision = $env:GITHUB_SHA; Stage = $stage; Checks = $checks.ToArray()
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $reports 'summary.json') -Encoding UTF8
}
