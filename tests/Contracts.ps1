#Requires -Version 5.1
# Offline contracts for the copied kit, versioned state and passive inventory.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$module = Import-Module (Join-Path $repo 'DevTools.State.psm1') -Force -PassThru
. (Join-Path $repo 'DevTools-Catalog.ps1')
function Confirm-Result([bool]$Ok, [string]$Label) {
    if (!$Ok) { throw "Failed: $Label" }
    Write-Host "PASS $Label"
}
function Confirm-Invalid($Kind, $Text, $Label) {
    Set-Content -LiteralPath $file -Encoding UTF8 -Value $Text
    $failed = $false
    try { $null = Read-DevToolsState $file $Kind } catch { $failed = $true }
    Confirm-Result $failed $Label
}
$work = Join-Path ([IO.Path]::GetTempPath()) ('試験 Việt Nam ' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $repo 'DevTools.Files.psd1')
    Confirm-Result (!(Compare-Object @($module.ExportedFunctions.Keys) $manifest.Functions)) 'export list matches loaded commands'
    Confirm-Result (!(Get-Command New-DiagnosticRow -ErrorAction SilentlyContinue)) 'private functions stay local'
    $files = @(Get-DevToolsModuleFiles)
    Confirm-Result ($files.Count -eq @($files | Sort-Object -Unique).Count) 'no duplicated kit entries'
    foreach ($path in $files) {
        Copy-Item -LiteralPath (Join-Path $repo $path) -Destination $work -ErrorAction Stop
    }
    $copy = Import-Module (Join-Path $work 'DevTools.State.psm1') -Force -PassThru
    Confirm-Result ($copy.ModuleBase -eq $work) 'kit imports from Unicode directory'
    Confirm-Result ($copy.ExportedFunctions.Count -eq $manifest.Functions.Count) 'copied kit exports complete API'

    $engine = (Get-Process -Id $PID).Path
    $fixture = Join-Path $work 'cli'
    $root = Join-Path $fixture '.codex\packages\standalone'
    $release = Join-Path $root 'releases\1.2.3-x86_64-pc-windows-msvc'
    $bin = Join-Path $release 'bin'
    $visible = Join-Path $fixture 'Programs\OpenAI\Codex\bin'
    $current = Join-Path $root 'current'
    New-Item -ItemType Directory -Path $bin,(Split-Path $visible),"$fixture\.local\bin","$fixture\npm\node_modules\@openai\codex" -Force | Out-Null
    Set-Content -LiteralPath "$release\codex-package.json" -Value '{"variant":"codex","entrypoint":"bin/codex.exe","version":"1.2.3","target":"x86_64-pc-windows-msvc"}'
    Set-Content -LiteralPath "$bin\codex.exe","$fixture\.codex\config.toml","$fixture\.local\bin\claude.exe" -Value 'fixture'
    New-Item -ItemType Junction -Path $current -Target $release | Out-Null
    New-Item -ItemType Junction -Path $visible -Target "$current\bin" | Out-Null
    $held = [IO.File]::OpenRead("$bin\codex.exe")
    $blocked = $false
    try { & $copy { param($p) Remove-CodexStandalone $p $p } $fixture } catch { $blocked = $_.Exception.Message -like 'Close CLI*' }
    finally { $held.Dispose() }
    Confirm-Result ($blocked -and (Test-Path -LiteralPath "$visible\codex.exe")) 'busy Codex leaves junctions intact'
    $result = & $copy { param($p) Remove-CodexStandalone $p $p } $fixture
    Confirm-Result ($result -and !(Test-Path -LiteralPath $release) -and !(Test-Path -LiteralPath $visible) -and (Test-Path -LiteralPath "$fixture\.codex\config.toml")) 'standalone Codex removal preserves user configuration'
    $blocked = $false
    try { & $copy { param($p) Remove-ClaudeStandalone $p } $fixture } catch { $blocked = $true }
    Confirm-Result ($blocked -and (Test-Path -LiteralPath "$fixture\.local\bin\claude.exe")) 'unknown Claude executable is retained'
    Set-Content -LiteralPath "$fixture\npm\node_modules\@openai\codex\package.json" -Value '{"name":"other"}'
    $blocked = $false
    try { & $copy { param($p) Remove-CliNpmPackage CodexCLI $p } $fixture } catch { $blocked = $_.Exception.Message -like 'Unexpected npm*' }
    Confirm-Result $blocked 'mismatched npm package is retained'
    Confirm-Result (!$DevToolsComponentLabels.Contains('CodexCLI') -and !$DevToolsComponentLabels.Contains('ClaudeCLI')) 'external CLIs are uninstall-only'

    $legacy = Join-Path $work 'legacy.ps1'
    Set-Content -LiteralPath $legacy -Encoding UTF8 -Value @(
        '. (Join-Path $PSScriptRoot "DevTools-Removal.ps1")',
        'if (!$DevToolsRoot -or !(Get-Command Read-DevToolsState -ErrorAction SilentlyContinue)) { exit 1 }',
        'if (!(Get-Command Get-DevToolsUserRemovals -ErrorAction SilentlyContinue)) { exit 1 }'
    )
    & $engine -NoProfile -ExecutionPolicy Bypass -File $legacy
    Confirm-Result ($LASTEXITCODE -eq 0) 'older kit can still dot-source the refreshed removal helper'

    $installRows = @(& $copy { param($labels) Get-DevToolsDisplayRows $labels } $DevToolsComponentLabels)
    $removeLabels = @{}
    foreach ($key in $DevToolsComponentLabels.Keys) { $removeLabels[$key] = $DevToolsComponentLabels[$key] }
    foreach ($key in 'CodexCLI','SharedCore','ClaudeCLI') { $removeLabels[$key] = $key }
    $removeRows = @(& $copy { param($labels) Get-DevToolsDisplayRows $labels } $removeLabels)
    Confirm-Result (($removeRows.Key -join ',') -eq 'Development,BuildTools,Documents,SharedCore,AgentEnv,AgentInstructions,AntigravityApp,AntigravityCLI,Claude,ClaudeCLI,Codex,CodexCLI') 'each desktop app is immediately followed by its CLI'
    Confirm-Result (($installRows.Key -join ',') -eq (($removeRows.Key | Where-Object { $DevToolsComponentLabels.Contains($_) }) -join ',')) 'install follows the same order without uninstall-only rows'
    Confirm-Result ((($installRows.Group | Select-Object -Unique) -join ',') -eq 'System tools,Shared environment,Antigravity,Claude,Codex') 'install groups tools by agent'
    Confirm-Result (($removeRows.Group[-6..-1] -join ',') -eq 'Antigravity,Antigravity,Claude,Claude,Codex,Codex') 'removal groups each desktop and CLI pair together'

    $defaults = @(Get-DevToolsSelection $DevToolsComponentLabels @{})
    Confirm-Result ($defaults.Count -eq 8 -and 'BuildTools' -notin $defaults) 'default selection'
    $none = @(Get-DevToolsSelection $DevToolsComponentLabels @{ Components = @() })
    Confirm-Result (!$none.Count) 'foundation only'
    $build = @(Get-DevToolsSelection $DevToolsComponentLabels @{ Components = @(); InstallBuildTools = $true })
    Confirm-Result (($build -join ',') -eq 'BuildTools') 'standalone BuildTools'
    $skip = @(Get-DevToolsSelection $DevToolsComponentLabels @{ SkipExtras = $true; SkipDesktopApps = $true })
    Confirm-Result (($skip -join ',') -eq 'AgentEnv,AgentInstructions') 'skip desktop and extras'
    $pick = @(Get-DevToolsSelection $DevToolsComponentLabels @{ Components = 'Codex','AgentEnv','Codex'; SkipAgentEnv = $true })
    Confirm-Result (($pick -join ',') -eq 'Codex') 'deduplicate explicit components'
    $skipAll = @{ SkipExtras = $true; SkipDesktopApps = $true; SkipAgentEnv = $true; SkipAgentInstructions = $true }
    Confirm-Result (@(Get-DevToolsSelection $DevToolsComponentLabels $skipAll).Count -eq 0) 'all skips combined'

    foreach ($label in 'Version','バージョン','Phiên bản') {
        $catalog = "{0}{1}-------{1}12.1.3{1}11.0" -f $label,[Environment]::NewLine
        Confirm-Result ((ConvertFrom-DevToolsWingetCatalog $catalog) -eq '12.1.3') "catalog $label"
    }
    foreach ($label in 'Application','開発ツール','Ứng dụng') {
        $line = "$label    Test.App    2.1.3    2.2.0"
        Confirm-Result ((ConvertFrom-DevToolsWingetList $line Test.App) -eq '2.1.3') "installed $label"
    }
    Confirm-Result (!(ConvertFrom-DevToolsWingetList 'X Test.AppExtra 3' Test.App)) 'no partial ID'
    Confirm-Result (!(ConvertFrom-DevToolsWingetList 'X TestXApp 3' Test.App)) 'literal punctuation'
    Confirm-Result (!(ConvertFrom-DevToolsWingetCatalog 'No package found')) 'empty catalog'
    Confirm-Result (!(Test-VersionAtLeast 'Unknown' '2.0')) 'unknown version'
    Confirm-Result (Test-VersionAtLeast '2.0.0.0' '2') 'trailing version zeros'
    Confirm-Result (!(Test-VersionAtLeast '1.2-beta' '1.2')) 'no numeric guess for prerelease'

    $now = Get-Date
    $info = @{ LastRunTime = $now; LastTaskResult = 1 }
    $task = @{ State = 'Running' }
    Confirm-Result (!(Test-DevToolsTaskResult $task $info $now test)) 'running task not treated as failed'
    $task.State = 'Ready'
    $failed = $false
    try { $null = Test-DevToolsTaskResult $task $info $now test } catch { $failed = $true }
    Confirm-Result $failed 'completed task failure propagated'
    $info.LastTaskResult = 0
    Confirm-Result (Test-DevToolsTaskResult $task $info $now test) 'successful task retry'
    Confirm-Result (!(Test-DevToolsTaskResult $task $info $now.AddMinutes(1) test)) 'ignore previous session result'

    $sample = Join-Path $work 'Example App'
    New-Item -ItemType Directory -Path $sample | Out-Null
    $source = Join-Path $sample '設定.json'
    Set-Content -LiteralPath $source -Value '{"preference":true}' -Encoding UTF8
    $saved = Save-DevToolsAppData $work $sample Sample fixture LocalState
    $restored = Join-Path $work 'restored.json'
    Copy-Item -LiteralPath (Join-Path $saved '設定.json') -Destination $restored
    Confirm-Result ((Get-FileHash $source).Hash -eq (Get-FileHash $restored).Hash) 'app backup and manual restore preserve bytes'
    Confirm-Result ((Save-DevToolsAppData $work $sample Sample fixture LocalState) -eq $saved) 'backup retry reuses operation directory'
    $failed = $false
    try { $null = Save-DevToolsAppData $work "$work\missing" Sample fixture BadSource } catch { $failed = $true }
    Confirm-Result $failed 'failed backup stops removal'

    $file = Join-Path $work 'marker.json'
    Confirm-Invalid Marker '' 'empty state rejected'
    Confirm-Invalid Marker '{' 'truncated state rejected'
    Confirm-Invalid Marker '[{"ShareCaches":true}]' 'array root rejected'
    Confirm-Invalid Marker '{}' 'missing cache mode rejected'
    Confirm-Invalid Marker '{"ShareCaches":"false"}' 'string booleans rejected'
    Confirm-Invalid Marker '{"ShareCaches":true,"SchemaVersion":4}' 'future schema rejected'
    Confirm-Invalid Marker '{"ShareCaches":false,"OwnedPackages":"Git.Git"}' 'scalar ownership rejected'
    Confirm-Invalid Marker '{"ShareCaches":true,"FailedFamilies":[""]}' 'empty family rejected'
    Confirm-Invalid Queue '{"Version":1,"Operations":[{}]}' 'invalid queue entry rejected'
    Confirm-Invalid Settings '{"Version":1,"Entries":[{"Name":"X"}]}' 'incomplete change rejected'
    Confirm-Invalid Settings '{"Version":1,"Entries":[{"Name":"X","Original":0,"Applied":1},{"Name":"X","Original":1,"Applied":2}]}' 'duplicate journal key rejected'
    Confirm-Invalid Operation '{"Version":1,"Status":"Running"}' 'incomplete checkpoint rejected'
    Confirm-Invalid Desktop '{"Packages":"Claude"}' 'invalid desktop list rejected'

    $state = [pscustomobject]@{ ShareCaches = $true; CoreInstalled = $true; AgentEnvInstalled = $true; FailedFamilies = @('Development') }
    Write-DevToolsState $file $state
    Confirm-Result ((Read-DevToolsState $file Marker).ShareCaches) 'legacy state accepted'
    $state | Add-Member -NotePropertyName SchemaVersion -NotePropertyValue 3
    Write-DevToolsState $file $state
    Confirm-Result ((Read-DevToolsState $file Marker).SchemaVersion -eq 3) 'version 3 round trip'
    $before = (Get-FileHash -LiteralPath $file).Hash
    $cache = Join-Path $work 'cache\uv'
    $lib = Join-Path $work 'envs\agent\Lib\site-packages'
    foreach ($dir in $cache, "$work\envs\agent\Scripts", "$lib\demo_lib-1.2.3.dist-info") {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [IO.File]::WriteAllBytes("$cache\test.dat", [byte[]](1,2,3))
    [IO.File]::WriteAllBytes("$work\envs\agent\Scripts\python.exe", [byte[]]@())
    Write-DevToolsState "$work\.desktop-apps.json" @{ RequestedPackages = @('Example'); FailedPackages = @('Example.Failed') }
    Write-DevToolsState "$work\.user-uninstall.json" @{ Version = 1; Operations = @(@{
        Family = 'Documents'; Id = [guid]::NewGuid().ToString('N'); Sids = @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value); RemoveSettings = $true
    }) }
    $null = Start-DevToolsOperation $work Install @('Development') @{ Secret = 'do-not-export' }
    Set-Content -LiteralPath "$work\.settings.json" -Value '{' -Encoding UTF8
    $health = @(Get-DevToolsHealth $work $state -IncludeCacheSize)
    function Confirm-Row($Name,$Status) {
        Confirm-Result (@($health | Where-Object { $_.Name -eq $Name -and $_.Status -eq $Status }).Count -eq 1) "$Name $Status"
    }
    Confirm-Row uv Missing
    Confirm-Row Development Incomplete
    Confirm-Row AgentEnv Present
    Confirm-Row demo_lib Installed
    Confirm-Row Example Requested
    Confirm-Row Example.Failed Incomplete
    Confirm-Row Documents Pending
    Confirm-Row Install Running
    Confirm-Row Record Unreadable
    Confirm-Result (($health | Where-Object Name -eq 'cache\uv').Detail -eq '3 bytes') 'cache measurement'
    Confirm-Result (($health | Where-Object Name -eq 'demo_lib').Detail -eq '1.2.3') 'package metadata version'
    Confirm-Result (($health | ConvertTo-Json) -notmatch 'do-not-export|S-1-5-') 'report excludes signatures and SIDs'
    Confirm-Result ((Get-FileHash -LiteralPath $file).Hash -eq $before) 'marker unchanged'
    $state.ShareCaches = $false
    $health = @(Get-DevToolsHealth $work $state)
    Confirm-Row Mode Private
    Confirm-Result (!($health | Where-Object Name -eq 'cache\uv')) 'private report skips shared folders'
} finally {
    if ($copy) { Remove-Module $copy }
    Remove-Item -LiteralPath $work -Recurse -Force
}
