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
exit /b 0
'@
    $WingetOkCodes = @(0)
    $resolvedWingetVersions = @{}
    $inventory = @{}
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'install and verify'
    Assert-Result $inventory.ContainsKey('Test.Tool') $true 'confirmed new package'
    $inventory.Clear()
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'reuse current'
    Assert-Result $inventory.Count 0 'existing package preserved'
    [IO.File]::Delete($flag)
    Set-Content -LiteralPath (Join-Path $work 'unknown') -Value '1'
    Assert-Result (Install-WingetPackage $fake Test.Tool) $true 'initial inventory unavailable'
    Assert-Result $inventory.Count 0 'unknown ownership preserved'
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
    $global:LASTEXITCODE = 0
} finally {
    Remove-Module $module
    Remove-Item -LiteralPath $work -Recurse -Force
}
