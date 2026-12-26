#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$module = Import-Module (Join-Path $repo 'DevTools.State.psm1') -Force -PassThru
. (Join-Path $repo 'Winget-Helpers.ps1')
. (Join-Path $repo 'DevTools-Catalog.ps1')
function Assert-Result($Actual, $Expected, $Label) {
    if ($Actual -cne $Expected) { throw "$Label expected '$Expected', received '$Actual'" }
    Write-Host "PASS $Label"
}
$work = Join-Path ([IO.Path]::GetTempPath()) ('devtools-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $file = Join-Path $work 'test.json'
    & $module { param($Path) $script:journalFile = $Path } $file
    $probe = 'DEVTOOLS_TEST_' + [guid]::NewGuid().ToString('N')
    Set-DevToolsEnvironmentValue $probe 'temporary' Process
    Assert-Result ([Environment]::GetEnvironmentVariable($probe)) temporary 'process variable set'
    Set-DevToolsEnvironmentValue $probe $null Process
    Assert-Result ($null -eq [Environment]::GetEnvironmentVariable($probe)) $true 'missing variable restored as absent'
    $store = @{ Value = 'original' }
    $read = { $store.Value }
    $write = { param($v) $store.Value = $v }
    Set-DevToolsSetting Test Setting 'one' $read $write
    Set-DevToolsSetting Test Setting 'two' $read $write
    Assert-Result $store.Value 'two' 'journal update'
    Restore-DevToolsSetting Setting $read $write
    Assert-Result $store.Value 'original' 'retain initial value'
    Set-DevToolsSetting Test Setting 'one' $read $write
    $store.Value = 'admin'
    Restore-DevToolsSetting Setting $read $write
    Assert-Result $store.Value 'admin' 'later edits preserved'
    Assert-Result (Get-DevToolsJournal).Entries.Count 0 'empty journal round-trip'

    $store.Value = 'initial'
    $caught = $false
    try {
        Set-DevToolsSetting Test Rollback 'broken' $read {
            param($v)
            $store.Value = $v
            if ($v -eq 'broken') { throw 'simulated setter failure' }
        }
    } catch { $caught = $true }
    Assert-Result $caught $true 'setter propagates failure'
    Assert-Result $store.Value 'initial' 'failed setter reversed'
    Restore-DevToolsSetting Rollback $read $write
    $raw = 'A;B\;C;B;D'
    $positions = Get-DevToolsPathPositions $raw B
    Assert-Result (Set-DevToolsPathPositions 'B;A;C;D;E' B $positions) 'A;B\;C;B;D;E' 'restore path order and duplicates'
    Assert-Result (Set-DevToolsPathPositions 'B;C;D' B '[]') 'C;D' 'remove only managed path'

    $legacy = [pscustomobject]@{ OwnedPackages = @('Gone','Offline'); ToolFamilies = @('Development') }
    $legacyFile = Join-Path $work 'marker.json'
    Write-DevToolsState $legacyFile $legacy
    Backup-DevToolsMarker $legacyFile $legacy
    Assert-Result (Get-FileHash "$legacyFile.before-v3").Hash (Get-FileHash $legacyFile).Hash 'migration backup'
    $catalog = @{ Development = @('Gone','Offline','Git.Git') }
    $rows = @(Get-DevToolsPackages $catalog 'Build' $legacy {
        param($id, $absent)
        if ($id -eq 'Gone') { $absent.Value = $true }
        if ($id -eq 'Git.Git') { '2.0' }
    })
    Assert-Result ($rows | Where-Object Id -eq Gone).Status Missing 'confirmed absent'
    Assert-Result ($rows | Where-Object Id -eq Offline).Status Unverified 'unavailable inventory'
    Assert-Result ($rows | Where-Object Id -eq Git.Git).Ownership Unknown 'unknown legacy ownership'
    $caught = $false
    try { Update-DevToolsOwnership $legacy $rows @('Offline') } catch { $caught = $true }
    Assert-Result $caught $true 'reject unconfirmed adoption'
    Update-DevToolsOwnership $legacy $rows @('Git.Git')
    Assert-Result ($legacy.OwnedPackages -join ',') 'Git.Git,Offline' 'reconcile confirmed missing only'
    Assert-Result $legacy.SchemaVersion 3 'upgraded marker'
    Assert-Result ($legacy.AdoptedPackages -join ',') Git.Git 'explicit adoption'
    Update-DevToolsOwnership $legacy $rows @()
    Assert-Result $legacy.AdoptedPackages.Count 1 'repeat migration'

    $op = Start-DevToolsOperation $work Uninstall @('A','B') @{ Clean = $false }
    $op.Completed += 'A'
    Save-DevToolsOperation $work $op B RecoveryRequired @('B')
    $conflict = Start-DevToolsOperation $work Uninstall @('A','B') @{ Clean = $true }
    Assert-Result ($null -eq $conflict) $true 'reject conflicting recovery'
    $retry = Start-DevToolsOperation $work Uninstall @('B','A') @{ Clean = $false }
    Assert-Result $retry.Attempt 2 'interrupted run resumed'
    Assert-Result ($retry.Completed -join ',') A 'preserve completed removals'
    Save-DevToolsOperation $work $retry Finish Completed
    $next = Start-DevToolsOperation $work Install @('C') @{}
    Assert-Result $next.Attempt 1 'new plan after completion'
    Assert-Result (Test-Path -LiteralPath (Join-Path $work '.operation.previous.json')) $true 'previous report retained'
    $outer = Enter-DevToolsLock
    try {
        $inner = Enter-DevToolsLock
        try { Assert-Result ($null -ne $inner) $true 'nested installer lock' }
        finally { Exit-DevToolsLock $inner }
    } finally { Exit-DevToolsLock $outer }

    # Redirect Git configuration operations to a disposable file, including --system calls.
    $gitStub = Join-Path $work 'local-git.cmd'
    Set-Content -LiteralPath $gitStub -Encoding Ascii -Value @(
        '@echo off',
        'if "%3"=="--fixed-value" goto exact',
        'git config --file "%~dp0test.gitconfig" %3 %4 %5',
        'exit /b %errorlevel%',
        ':exact',
        'git config --file "%~dp0test.gitconfig" %3 %4 %5 %6'
    )
    & $gitStub config --system --add core.autocrlf input
    & $gitStub config --system --add core.autocrlf false
    Update-DevToolsGit $gitStub core.autocrlf true
    Assert-Result (& $gitStub config --system --get-all core.autocrlf) true 'collapse multiple Git values'
    Update-DevToolsGit $gitStub core.autocrlf -Restore
    Assert-Result ((& $gitStub config --system --get-all core.autocrlf) -join ',') 'input,false' 'restore ordered Git values'
    Update-DevToolsSafeDirectory $gitStub 'C:/Shared/*'
    & $gitStub config --system --add safe.directory 'D:/Later/*'
    Update-DevToolsSafeDirectory $gitStub 'C:/Shared/*' -Restore
    Assert-Result (& $gitStub config --system --get-all safe.directory) 'D:/Later/*' 'only remove the managed Git directory'
    Assert-Result $op.Id $retry.Id 'stable user operation ID on retry'

    $personal = "    indent{0}text   {0}{0}" -f [Environment]::NewLine
    $inputText = "BEGIN content END{0}{0}{1}" -f [Environment]::NewLine, $personal
    Assert-Result (Get-DevToolsPersonalText $inputText BEGIN END) $personal 'personal whitespace'
    Assert-Result (Get-DevToolsPath 'X;B;A;A' A B $true) 'X;A;B' 'PATH priority'
    Assert-Result (Get-DevToolsPath 'X;A;B' A B $false) 'X;B' 'NoDefault'
    Assert-Result (@(Get-DevToolsRemovalIds @('A','B') @('A') $false) -join ',') A 'owned only'
    Assert-Result @(Get-DevToolsRemovalIds @('A') $null $false).Count 0 'legacy state'
    Assert-Result @(Get-DevToolsRemovalIds @('A','B') $null $true).Count 2 'explicit removal'
    Assert-Result (Test-VersionAtLeast '1.12' '1.9.0') $true 'numeric versions'

    # Extract just the function under test without running the elevated entry point.
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'Setup-DevTools.ps1'), [ref]$null, [ref]$errors)
    if ($errors) { throw $errors[0] }
    $definition = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Install-WingetPackage' }, $true)
    . ([scriptblock]::Create($definition.Extent.Text))
    $code = $ast.Find({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -like 'import sys;*sys.base_prefix*' }, $true).Value
    $result = @(& python -I -c $code)
    Assert-Result $LASTEXITCODE 0 'Python version command'
    Assert-Result $result.Count 2 'Python version and prefix'

    $fake = Join-Path $work 'winget.cmd'
    $flag = Join-Path $work 'installed'
    Set-Content -LiteralPath $fake -Encoding Ascii -Value @'
@echo off
if "%1"=="show" (
  echo Version
  echo -------
  echo 2.0
  exit /b 0
)
if "%1"=="list" (
  if exist "%~dp0installed" (
    echo Sample Test.Tool 2.0
    exit /b 0
  )
  if exist "%~dp0unknown" exit /b 1
  exit /b -1978335212
)
if exist "%~dp0fail" exit /b 1
echo ok>"%~dp0installed"
if exist "%~dp0restart" exit /b 3010
exit /b 0
'@
    $WingetOkCodes = @(0)
    $resolvedWingetVersions = @{}
    $inventory = @{}
    $preExisting = @{}
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'install and verify'
    Assert-Result $inventory.ContainsKey('Test.Tool') $true 'confirmed new package'
    $inventory.Clear()
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'reuse current'
    Assert-Result $inventory.Count 0 'existing package preserved'
    Assert-Result $preExisting.ContainsKey('Test.Tool') $true 'existing package inventoried'
    [IO.File]::Delete($flag)
    Set-Content -LiteralPath (Join-Path $work 'unknown') -Value '1'
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'initial inventory unavailable'
    Assert-Result $inventory.Count 0 'unknown ownership preserved'
    [IO.File]::Delete($flag)
    $RunContext = @{ Operation = @{ Restart = $false } }
    Set-Content -LiteralPath (Join-Path $work 'restart') -Value '1'
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'verified after restart request'
    Assert-Result $RunContext.Operation.Restart $true 'restart flag'
    [IO.File]::Delete($flag)
    Set-Content -LiteralPath (Join-Path $work 'fail') -Value '1'
    $resolvedWingetVersions.Clear()
    Assert-Result (Install-WingetPackage $fake Test.Tool) $false 'failed installer'
    Assert-Result $resolvedWingetVersions.Count 0 'failed version excluded'
    Assert-Result (@(Get-DevToolsCompletedFamilies @('Development','Documents') @('Documents')) -join ',') Development 'only successful families cancel pending operations'
    Assert-Result @(Get-DevToolsCompletedFamilies @('Documents') @('Documents')).Count 0 'failed reinstall retains pending operations'

    # Run the wrapper in a disposable kit with only the catalog and stub setup.
    $wrapper = Join-Path $work 'Install-DevTools.ps1'
    $stub = Join-Path $work 'Setup-DevTools.ps1'
    $source = Get-Content -LiteralPath (Join-Path $repo 'Install-DevTools.ps1') -Raw
    $source = $source.Replace('#Requires -RunAsAdministrator','').Replace('C:\DevTools', $work)
    Set-Content -LiteralPath $wrapper -Value $source -Encoding UTF8
    Copy-Item -LiteralPath (Join-Path $repo 'DevTools-Catalog.ps1') -Destination $work
    foreach ($item in 'DevTools-Removal.ps1','DevTools.State.psm1','DevTools.Settings.ps1','DevTools.Lifecycle.ps1') {
        Copy-Item -LiteralPath (Join-Path $repo $item) -Destination $work
    }
    $engine = (Get-Process -Id $PID).Path
    foreach ($status in 0,2,1) {
        $body = switch ($status) {
            0 { 'return' }
            2 { '$Failures.Add("Test.Tool")' }
            1 { 'throw "Simulated failure"' }
        }
        Set-Content -LiteralPath $stub -Value ('param([Collections.Generic.List[string]]$Failures) ' + $body)
        $ErrorActionPreference = 'Continue'
        $null = & $engine -NoProfile -ExecutionPolicy Bypass -File $wrapper -Components Documents 2>&1
        $ErrorActionPreference = 'Stop'
        Assert-Result $LASTEXITCODE $status "wrapper exit $status"
    }
    # Isolate the Windows adapters inside the test module. The simulated key lives in the scratch directory.
    $fixture = & $module {
        param($Scratch)
        $script:registryFixture = [pscustomobject]@{ Kind = 'ExpandString'; Data = '%TEMP%|old' }
        $script:registryFixture | Add-Member ScriptMethod GetValueNames { 'FixtureValue' }
        $script:registryFixture | Add-Member ScriptMethod GetValueKind { $this.Kind }
        $script:registryFixture | Add-Member ScriptMethod GetValue { $this.Data }
        function script:Get-Item { param($LiteralPath) $script:registryFixture }
        function script:New-ItemProperty {
            param($LiteralPath,$Name,$PropertyType,$Value,[switch]$Force)
            $script:registryFixture.Kind = $PropertyType
            $script:registryFixture.Data = $Value
        }
        function script:Get-LocalGroupMember {
            param($Group)
            foreach ($value in $Group.Members) { [pscustomobject]@{ SID = @{ Value = $value } } }
        }
        function script:Add-LocalGroupMember { param($Group,$Member) $Group.Members += $Member }
        function script:Remove-LocalGroupMember {
            param($Group,$Member)
            $Group.Members = @($Group.Members | Where-Object { $_ -ne $Member })
        }
        Update-DevToolsRegistry SharedCore $Scratch FixtureValue String 'new'
        $script:registryFixture
    } $work
    Assert-Result $fixture.Data new 'simulated registry write'
    Update-DevToolsRegistry SharedCore $work FixtureValue String 'new' -Restore
    Assert-Result $fixture.Kind ExpandString 'registry kind preserved'
    Assert-Result $fixture.Data '%TEMP%|old' 'unexpanded registry data preserved'
    $group = @{ SID = @{ Value = 'fixture' }; Members = @('existing') }
    Update-DevToolsMembership $group added $true
    Update-DevToolsMembership $group existing $false
    Assert-Result ($group.Members -join ',') added 'simulated group changes'
    $group.Members += 'later'
    Update-DevToolsMembership $group added $false -Restore
    Update-DevToolsMembership $group existing $false -Restore
    Assert-Result ($group.Members -join ',') 'later,existing' 'restore membership and preserve unrelated members'
    $global:LASTEXITCODE = 0
} finally {
    Remove-Module $module
    Remove-Item -LiteralPath $work -Recurse -Force
}
