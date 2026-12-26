#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
Maintains the shared uv/Python foundation, permissions, cache configuration and selected machine-wide
winget tools. Normally called by Install-DevTools.ps1, which opens the component selector.
Use -ToolFamilies Development,Documents,AntigravityCLI to select winget families directly.
-InstallBuildTools is separate from -ToolFamilies. An empty family list maintains the foundation only.
-ShareCaches enables shared caches on the first setup. Existing cache modes cannot be changed in place.
Latest available tool versions are resolved when setup runs. Current installations are reused.
The kit is copied to C:\DevTools\setup.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'WriterMembers',
    Justification = 'Used inside Initialize-WritersGroup via script scope.')]
[CmdletBinding()]
param(
    [switch]$ShareCaches,
    [switch]$SkipExtras,
    [System.Collections.Generic.List[string]]$Failures,
    [hashtable]$RunContext,
    [ValidateSet('Development', 'Documents', 'AntigravityCLI')]
    [AllowEmptyCollection()][string[]]$ToolFamilies = @('Development', 'Documents', 'AntigravityCLI'),
    [switch]$InstallBuildTools,
    # Let standard users create symlinks (the Hugging Face cache needs them, otherwise files are duplicated).
    [switch]$EnableDeveloperMode,
    # Who may WRITE the shared caches (with -ShareCaches), via the local group $WritersGroup:
    #   AllUsers (default): every account that can sign in to this machine (NT AUTHORITY\Authenticated Users),
    #            including users created later and agent sandbox accounts (e.g. Codex). No per-machine edits needed.
    #   Members: only the accounts in -WriterMembers (plus anyone an admin adds to the group later).
    [ValidateSet('AllUsers', 'Members')][string]$Writers = 'AllUsers',
    [string[]]$WriterMembers = @(),
    [string]$WritersGroup = 'DevTools Writers',
    # Folders holding repos shared between users/agents -> added to git safe.directory (system level).
    [string[]]$SharedRepoRoots = @(),
    [ValidateSet('', 'true', 'false', 'input')][string]$GitAutoCrlf = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest on PS 5.1 is very slow when showing progress
. (Join-Path $PSScriptRoot 'Winget-Helpers.ps1')
. (Join-Path $PSScriptRoot 'DevTools-Catalog.ps1')

# ============================================================================
# Tools are resolved from their official release catalogs at run time. Python stays within the
# minor version supported by agent-env/pyproject.toml, and uv resolves the latest compatible patch.
# OCR language assets retain their verified model revisions independently of the Tesseract tool.
# ============================================================================
$Pinned = @{
    # Keep the interpreter series in sync with the agent environment's requires-python constraint.
    Python     = '3.13'
    # Tesseract language data, pinned by repo + commit + SHA256 (repo tesseract-ocr/<Repo>).
    # Compared on 2026-11-25: Vietnamese is more accurate with standard (tessdata) than fast;
    # Japanese/Chinese are much better with fast. eng/jpn fast equal the files bundled by the installer.
    TessdataCommits = @{
        'tessdata'      = 'ced78752cc61322fb554c280d13360b35b8684e4'
        'tessdata_fast' = '87416418657359cb625c412a48b6e1d6d41c29bd'
    }
    Tessdata   = @(
        @{ Lang = 'eng';          Repo = 'tessdata_fast'; Sha256 = '7D4322BD2A7749724879683FC3912CB542F19906C83BCC1A52132556427170B2' }
        @{ Lang = 'vie';          Repo = 'tessdata';      Sha256 = '164D9BED7E5A6444586D39434CC1ADF4DF976CFE23CFFD6468E444C94703640A' }
        @{ Lang = 'jpn';          Repo = 'tessdata_fast'; Sha256 = '1F5DE9236D2E85F5FDF4B3C500F2D4926F8D9449F28F5394472D9E8D83B91B4D' }
        @{ Lang = 'jpn_vert';     Repo = 'tessdata_fast'; Sha256 = 'BF1E2640954691797E2DC14F38533E601B59EE37958698AE0F0B81DC6F09C71B' }
        @{ Lang = 'chi_sim';      Repo = 'tessdata_fast'; Sha256 = 'A5FCB6F0DB1E1D6D8522F39DB4E848F05984669172E584E8D76B6B3141E1F730' }
        @{ Lang = 'chi_sim_vert'; Repo = 'tessdata_fast'; Sha256 = '20590DE84725BAB69CDE93BD6E8ED360A13CC5421A7E7364DDEB93E9AF53D6DA' }
        @{ Lang = 'chi_tra';      Repo = 'tessdata_fast'; Sha256 = '529C5B5797D64B126065CD55F2BB4C7FD7B15790798091B1FF259941A829330B' }
        @{ Lang = 'chi_tra_vert'; Repo = 'tessdata_fast'; Sha256 = '1DF02A4B210E5C217B783819538B63E9DFE6904E2B5E53B62664F1B9F7A989D0' }
    )
}

$root = 'C:\DevTools'
$bin = Join-Path $root 'bin'
$python = Join-Path $root 'python'
$cache = Join-Path $root 'cache'
$uv = Join-Path $bin 'uv.exe'
$marker = Join-Path $root '.devtools-managed'
$SidSystem = 'S-1-5-18'
$SidAdmins = 'S-1-5-32-544'
$SidUsers = 'S-1-5-32-545'
$SidAuthUsers = 'S-1-5-11'
# On the first run, $root may only contain $root\setup (scripts, agent-env...) and/or
# these scripts directly in $root (legacy layout).
$BootstrapFiles = @('Setup-DevTools.ps1', 'Test-DevTools.ps1')
$BootstrapDir = 'setup'
# Kit contents (copied into $root\setup when the kit is run from somewhere else).
$KitItems = @('DevTools.Lifecycle.ps1','DevTools.Settings.ps1','Get-DevToolsInventory.ps1','Update-DevToolsInventory.ps1','DevTools.State.psm1', 'Install-DevTools.ps1', 'Setup-DevTools.ps1', 'Install-AgentEnv.ps1', 'Install-AgentInstructions.ps1',
    'Install-DesktopApps.ps1', 'Install-AntigravityApp.ps1', 'Winget-Helpers.ps1', 'DevTools-Catalog.ps1', 'DevTools-Removal.ps1', 'Uninstall-DevTools.ps1', 'Uninstall-UserTools.ps1', 'Test-DevTools.ps1', 'Test-CodexComputerUse.ps1', 'codex-runtime-check.py', 'agent-instructions.md', 'README.md', 'SECURITY.md', 'LICENSE', 'agent-env')
# winget exit codes treated as success: 0, already installed (0x8A150061), no applicable upgrade (0x8A15002B).
$WingetOkCodes = @(0, -1978335135, -1978335189)
. (Join-Path $PSScriptRoot 'DevTools-Removal.ps1')
$inventory = @{}
$resolvedWingetVersions = @{}
if ($SkipExtras) { $ToolFamilies = @() }

function Get-Sid([string]$Sid) { [System.Security.Principal.SecurityIdentifier]::new($Sid) }

# SID-based ACLs (work on localized Windows). Only Admins/SYSTEM can write tools;
# the writers group (if any) gets Modify; Users get read/execute.
function Set-DevAcl([string]$Path, [string]$WriterSid) {
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner((Get-Sid $SidAdmins))
    $entries = @(
        @{ Sid = $SidSystem; Rights = 'FullControl' },
        @{ Sid = $SidAdmins; Rights = 'FullControl' },
        @{ Sid = $SidUsers; Rights = 'ReadAndExecute' }
    )
    if ($WriterSid) { $entries += @{ Sid = $WriterSid; Rights = 'Modify' } }
    foreach ($entry in $entries) {
        $rule = [System.Security.AccessControl.FileSystemAccessRule]::new((Get-Sid $entry.Sid), [System.Security.AccessControl.FileSystemRights]$entry.Rights, 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
}
function New-DevDir([string]$Path, [string]$WriterSid = '') {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe directory: $Path" }
    } else { New-Item -ItemType Directory -Path $Path | Out-Null }
    Set-DevAcl $Path $WriterSid
}
function Invoke-Checked([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed (exit $LASTEXITCODE)" }
}
function Get-CheckedOutput([string]$Exe, [string[]]$Arguments) {
    # PS 5.1 turns redirected stderr lines into errors, which 'Stop' would make fatal; rely on the exit code.
    $ErrorActionPreference = 'Continue'
    $out = (& $Exe @Arguments 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed (exit $LASTEXITCODE): $out" }
    $out
}
# Append $Dir to the END of Machine PATH, keeping %SystemRoot%-style entries and REG_EXPAND_SZ.
function Add-MachinePath([string]$Dir) {
    Update-DevToolsPathEntry SharedCore $Dir '' $true
    $env:Path = ((@($env:Path -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ine $Dir.TrimEnd('\') }) + $Dir) -join ';')
}
function Initialize-WritersGroup {
    $group = Get-LocalGroup -Name $WritersGroup -ErrorAction SilentlyContinue
    if (!$group) {
        $group = New-LocalGroup -Name $WritersGroup -Description "Write access to shared caches in $root"
        $script:createdGroupSid = $group.SID.Value
        Save-Marker @{ WritersSid = $group.SID.Value }
        Write-Host "Created local group '$WritersGroup'."
    }
    $current = @(Get-LocalGroupMember -Group $group | ForEach-Object { $_.SID.Value })
    if ($Writers -eq 'AllUsers') {
        if ($current -notcontains $SidAuthUsers) {
            Update-DevToolsMembership $group $SidAuthUsers $true
            Write-Host "Added Authenticated Users to '$WritersGroup': every account on this machine can write shared caches (next sign-in)."
        }
    } elseif ($current -contains $SidAuthUsers) {
        Update-DevToolsMembership $group $SidAuthUsers $false
        Write-Host "Removed Authenticated Users from '$WritersGroup' (Members mode)."
    }
    foreach ($name in $WriterMembers) {
        # Accepts a local name, MACHINE\user, AzureAD\user or a SID.
        try { $sid = ([System.Security.Principal.NTAccount]$name).Translate([System.Security.Principal.SecurityIdentifier]).Value }
        catch { if ($name -match '^S-1-') { $sid = $name } else { Write-Warning "Account '$name' not found; skipped."; continue } }
        if ($current -notcontains $sid) {
            Update-DevToolsMembership $group $sid $true
            Write-Host "Added '$name' to '$WritersGroup' (takes effect at next sign-in)."
        }
    }
    if ($Writers -eq 'Members' -and !@(Get-LocalGroupMember -Group $group).Count) {
        Write-Warning "'$WritersGroup' has no members: nobody can write shared caches. Pass -WriterMembers or add accounts to the group."
    }
    $group.SID.Value
}
function Install-WingetPackage([string]$Exe, [string]$Id, [string[]]$Extra = @()) {
    $absent = $false
    $installed = @(Get-WingetInstalledVersion $Exe $Id ([ref]$absent))
    if ($installed.Count -and !$inventory.ContainsKey($Id) -and $null -ne $preExisting) { $preExisting[$Id] = $true }
    if ($absent -and $null -ne $preExisting) {
        $preExisting.Remove($Id)
        $inventory.Remove($Id)
        if ($previousState.AdoptedPackages) {
            $previousState.AdoptedPackages = @($previousState.AdoptedPackages | Where-Object { $_ -ne $Id })
        }
    }
    $target = Get-WingetCatalogVersion $Exe $Id
    if (!$target) { Write-Warning "Cannot resolve $Id version."; return $false }
    $build = $Id -eq $DevToolsBuildToolsId
    foreach ($current in $installed) {
        if (Test-VersionAtLeast $current $target) {
            if ($build -and !(Test-DevToolsCompiler)) {
                Write-Warning 'Add the C++ workload to the existing Build Tools instance in Visual Studio Installer.'
                return $false
            }
            $resolvedWingetVersions[$Id] = $current
            Write-Host "$Id $current is current."
            return $true
        }
    }
    $wgArgs = @('install', '--id', $Id, '--exact', '--source', 'winget', '--scope', 'machine',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($target) { $wgArgs += @('--version', $target) }
    # Out-Host: keep winget output out of the function's return value (true/false).
    $wgArgs += $Extra
    & $Exe @wgArgs | Out-Host
    $installedExit = $LASTEXITCODE
    if ($installedExit -eq 3010 -and $RunContext.Operation) { $RunContext.Operation.Restart = $true }
    if ($installedExit -ne 3010 -and $WingetOkCodes -notcontains $installedExit) { Write-Warning "Check installation of $Id (exit $LASTEXITCODE)"; return $false }
    $after = @(Get-WingetInstalledVersion $Exe $Id | Where-Object { Test-VersionAtLeast $_ $target })
    if ($absent -and $after.Count -and $installedExit -in 0,3010) {
        $inventory[$Id] = $true
    }
    if (!$after.Count -or ($build -and !(Test-DevToolsCompiler))) {
        Write-Warning "Could not verify $Id after installation."
        return $false
    }
    $resolvedWingetVersions[$Id] = $after[0]
    $true
}

# ---------------------------------------------------------------------------
# 0. Validate version config before changing anything
# ---------------------------------------------------------------------------
# OS architecture from the environment: RuntimeInformation.OSArchitecture can be null on Windows PowerShell 5.1.
# A 32-bit process on 64-bit Windows sees x86 in PROCESSOR_ARCHITECTURE and the real value in PROCESSOR_ARCHITEW6432.
$arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$target = switch ($arch) { 'AMD64' { 'x86_64-pc-windows-msvc' } 'ARM64' { 'aarch64-pc-windows-msvc' } default { throw "Unsupported architecture: $arch" } }
if ($Pinned.Python -notmatch '^\d+\.\d+$') { throw 'Configure a supported Python minor version.' }
# Smart App Control blocks the unsigned python.exe (python-build-standalone) -> stop early, before any change.
$sac = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name VerifiedAndReputablePolicyState -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState
if ($sac -eq 1) { throw 'Smart App Control is ON and will block the unsigned python.exe this setup installs. Turn it off (Windows Security > App & browser control > Smart App Control) and rerun.' }
if ($sac -eq 2) { Write-Warning 'Smart App Control is in evaluation mode; Windows may switch it ON later and block python.exe. Consider turning it off.' }

# ---------------------------------------------------------------------------
# 1. Make sure $root is trustworthy before running anything elevated
# ---------------------------------------------------------------------------
# C:\ lets Authenticated Users create folders, so a marker file alone proves nothing.
# Later runs: $root must be owned by Administrators/SYSTEM.
# First run: only adopt an existing $root if it contains NOTHING but the setup kit.
$scriptLock = Enter-DevToolsLock
try {
$adoptFiles = @()
$previousState = $null
if (Test-Path -LiteralPath $root) {
    $rootItem = Get-Item -LiteralPath $root -Force
    if (!$rootItem.PSIsContainer -or ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe root: $root" }
    if (Test-Path -LiteralPath $marker -PathType Leaf) {
        $owner = (Get-Acl -LiteralPath $root).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        if ($owner -notin @($SidAdmins, $SidSystem)) { throw "$root has a marker but is owned by $owner, not Administrators. Possible tampering; inspect manually." }
        $previousState = Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([bool]$previousState.ShareCaches -ne [bool]$ShareCaches) { throw "Existing setup has ShareCaches=$($previousState.ShareCaches). Do not switch cache mode in place; review/migrate caches manually." }
    } else {
        $isReparse = { param($i) [bool]($i.Attributes -band [IO.FileAttributes]::ReparsePoint) }
        $setupDir = Join-Path $root $BootstrapDir
        # In $root: only the scripts and the 'setup' folder are allowed.
        $unexpected = @(Get-ChildItem -LiteralPath $root -Force | Where-Object {
                (& $isReparse $_) -or $(if ($_.PSIsContainer) { $_.Name -ne $BootstrapDir } else { $BootstrapFiles -notcontains $_.Name })
            })
        # In 'setup': admin-run kit (setup, test, agent-env...) - any content,
        # but no reparse points (junctions/symlinks) at any depth.
        if (Test-Path -LiteralPath $setupDir -PathType Container) {
            $unexpected += @(Get-ChildItem -LiteralPath $setupDir -Recurse -Force | Where-Object { & $isReparse $_ } |
                ForEach-Object { [pscustomobject]@{ Name = $_.FullName.Substring($root.Length + 1) + ' (reparse point)' } })
        }
        if ($unexpected.Count) { throw "$root exists without setup marker and contains unexpected items: $(($unexpected | ForEach-Object Name) -join ', '). Inspect or rename it first." }
        $adoptFiles = @(Get-ChildItem -LiteralPath $root -Force -File)
        if (Test-Path -LiteralPath $setupDir -PathType Container) { $adoptFiles += @(Get-Item -LiteralPath $setupDir -Force) }
    }
}

foreach ($id in $previousState.OwnedPackages) { if ($id) { $inventory[$id] = $true } }
$legacyFamilies = $previousState -and !$previousState.PSObject.Properties['ToolFamilies']
$writerSid = $previousState.WritersSid
$createdGroupSid = $previousState.CreatedGroupSid
$preExisting = @{}
foreach ($id in $previousState.PreExistingPackages) { if ($id) { $preExisting[$id] = $true } }

New-DevDir $root
foreach ($f in $adoptFiles) {
    # Make Administrators the owner, drop explicit ACEs, inherit only the new ACL of $root.
    # 'setup' folder: apply to the whole tree (/T).
    $tree = @(); if ($f.PSIsContainer) { $tree = @('/T') }
    Invoke-Checked "$env:SystemRoot\System32\icacls.exe" (@($f.FullName, '/setowner', "*$SidAdmins") + $tree + '/Q')
    Invoke-Checked "$env:SystemRoot\System32\icacls.exe" (@($f.FullName, '/reset') + $tree + '/Q')
}
function Save-Marker([hashtable]$Extra = @{}) {
    $data = [ordered]@{ ShareCaches = [bool]$ShareCaches; WritersMode = $(if ($ShareCaches) { $Writers } else { '' }); WritersGroup = $(if ($ShareCaches) { $WritersGroup } else { '' }); WritersSid = $writerSid }
    # Preserve the state of families installed in previous runs when they are not selected today.
    $data['AgentInstructions'] = $false
    $data['SchemaVersion'] = 3
    $data['CreatedGroupSid'] = $createdGroupSid
    $data['PreExistingPackages'] = @($preExisting.Keys | Sort-Object)
    $data['AdoptedPackages'] = @($previousState.AdoptedPackages | Where-Object { $_ -and $inventory.ContainsKey($_) })
    $data['CoreInstalled'] = [bool]$previousState
    $data['LegacyPaths'] = [bool]($previousState -and ($previousState.SchemaVersion -lt 3 -or $previousState.LegacyPaths))
    $data['LegacySettings'] = [bool]($previousState -and (!$previousState.SchemaVersion -or $previousState.LegacySettings))
    $data['OwnedPackages'] = @($inventory.Keys | Sort-Object)
    $data['RequireSymlink'] = [bool]$EnableDeveloperMode
    if ($previousState) {
        foreach ($name in @('UvVersion', 'PythonVersion', 'ToolFamilies', 'AntigravityCliVersion', 'AgentInstructions', 'CoreInstalled', 'FailedFamilies', 'RequireBrowser', 'AgentEnvInstalled')) {
            if ($previousState.PSObject.Properties[$name]) { $data[$name] = $previousState.$name }
        }
        if (!$previousState.PSObject.Properties['AgentInstructions']) {
            $data['AgentInstructions'] = Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'ClaudeCode\CLAUDE.md')
        }
    }
    foreach ($k in $Extra.Keys) { $data[$k] = $Extra[$k] }
    Write-DevToolsState $marker $data
}
Backup-DevToolsMarker $marker $previousState
Save-Marker
if ($RunContext -and !$RunContext.Operation) {
    $RunContext.Operation = Start-DevToolsOperation $root Install $RunContext.Components $RunContext.Options
    if (!$RunContext.Operation) { throw 'Resolve interrupted maintenance before continuing.' }
}
Save-DevToolsOperation $root $RunContext.Operation SharedCore
if ($ShareCaches) {
    $writerSid = Initialize-WritersGroup
    Save-Marker
}

# Kit run from elsewhere (USB, Downloads, git clone...) -> copy it into $root\setup so that
# Install-AgentEnv / Test / later runs use the admin-owned copy.
$kitDir = Join-Path $root $BootstrapDir
if ($PSScriptRoot -ine $kitDir -and $PSScriptRoot -ine $root) {
    if (!(Test-Path -LiteralPath $kitDir)) { New-Item -ItemType Directory -Path $kitDir | Out-Null }   # inherits the ACL of $root
    # Copy only the kit items (not the whole folder, e.g. when run from Downloads).
    foreach ($item in $KitItems) {
        $src = Join-Path $PSScriptRoot $item
        if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-Item -LiteralPath $src -Destination $kitDir -Force }
        elseif (Test-Path -LiteralPath $src -PathType Container) {
            # copy the folder CONTENTS (avoids agent-env\agent-env nesting when the target exists)
            $dst = Join-Path $kitDir $item
            if (!(Test-Path -LiteralPath $dst)) { New-Item -ItemType Directory -Path $dst | Out-Null }
            Copy-Item -Path (Join-Path $src '*') -Destination $dst -Recurse -Force
        }
    }
    Write-Host "Copied setup kit from $PSScriptRoot to $kitDir"
}

New-DevDir $bin
New-DevDir $python
New-DevDir $cache
$cacheDirs = [ordered]@{
    'uv'              = 'UV_CACHE_DIR'
    'huggingface'     = 'HF_HUB_CACHE'
    'huggingface-xet' = 'HF_XET_CACHE'
    'torch'           = 'TORCH_HOME'
    'playwright'      = 'PLAYWRIGHT_BROWSERS_PATH'
}
foreach ($name in $cacheDirs.Keys) { New-DevDir (Join-Path $cache $name) $writerSid }
# Shared model folder, no variable assigned (e.g. point OLLAMA_MODELS here if you use Ollama).
New-DevDir (Join-Path $root 'models') $writerSid

# ---------------------------------------------------------------------------
# 2. uv: resolve the latest stable release and verify the selected archive's SHA256
# ---------------------------------------------------------------------------
$uvStamp = Join-Path $bin 'uv.version'
$installedUv = ''
if (Test-Path -LiteralPath $uvStamp) { $installedUv = (Get-Content -LiteralPath $uvStamp -Raw).Trim() }
$uvOut = ''
$uvPattern = '^uv (?<version>\d+\.\d+\.\d+)(\s|$)'
if ((Test-Path -LiteralPath $uv -PathType Leaf) -and (Test-Path -LiteralPath (Join-Path $bin 'uvx.exe') -PathType Leaf)) {
    try { $uvOut = Get-CheckedOutput $uv @('--version') } catch { Write-Warning 'Existing uv could not be verified.' }
}
$uvCurrent = if ($uvOut -match $uvPattern) { $Matches.version }
$release = $null
$uvLatest = $null
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $release = Invoke-RestMethod -UseBasicParsing -Uri 'https://api.github.com/repos/astral-sh/uv/releases/latest' -UserAgent 'windows-devtools-setup' -Headers @{ Accept = 'application/vnd.github+json' } -TimeoutSec 30
    if ($release.tag_name -notmatch '^v?(\d+\.\d+\.\d+)$') { throw "Unexpected uv release tag: $($release.tag_name)" }
    $uvLatest = $Matches[1]
} catch {
    if (!$uvCurrent) { throw "Could not resolve the latest uv release: $($_.Exception.Message)" }
    Write-Warning "Could not check the latest uv release. Keeping uv $uvCurrent. $($_.Exception.Message)"
}
if ($uvLatest -and !(Test-VersionAtLeast $uvCurrent $uvLatest)) {
    $tmp = Join-Path $root ('install-' + [guid]::NewGuid().ToString('N'))
    New-DevDir $tmp
    try {
        $assetName = "uv-$target.zip"
        $asset = @($release.assets | Where-Object name -eq $assetName) | Select-Object -First 1
        if (!$asset) { throw "Latest uv release has no installer for $target." }
        $url = "https://github.com/astral-sh/uv/releases/download/$($release.tag_name)/$assetName"
        $expectedHash = if ($asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $Matches[1] } else {
            $checksum = (Invoke-WebRequest -UseBasicParsing -Uri "$url.sha256").Content
            if ($checksum -notmatch '(?m)^\s*([0-9a-fA-F]{64})(\s|$)') { throw 'Invalid uv release SHA256 checksum.' }
            $Matches[1]
        }
        $zip = Join-Path $tmp 'uv.zip'
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
        $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if ($hash -ne $expectedHash) { throw "uv archive SHA256 mismatch: got $hash" }
        Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $tmp 'expanded')
        foreach ($exe in @('uv.exe', 'uvx.exe', 'uvw.exe')) {
            $file = Get-ChildItem (Join-Path $tmp 'expanded') -Filter $exe -Recurse -File | Select-Object -First 1
            if (!$file) {
                if ($exe -eq 'uvw.exe') { continue }
                throw "Missing $exe in uv archive"
            }
            Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $bin $exe) -Force
        }
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force }
    $uvOut = Get-CheckedOutput $uv @('--version')
} else {
    Write-Host "uv $uvCurrent is already installed. Skipping download."
}
if ($uvOut -notmatch $uvPattern) { throw "Unexpected uv version: $uvOut" }
$uvVersion = $Matches.version
if ($uvLatest -and !(Test-VersionAtLeast $uvVersion $uvLatest)) { throw "uv $uvVersion is older than the resolved release $uvLatest." }
if ($installedUv -ne $uvVersion) { Set-Content -LiteralPath $uvStamp -Value $uvVersion -Encoding ASCII }
Write-Host $uvOut

# ---------------------------------------------------------------------------
# 3. Machine environment variables. PATH first so the later broadcasts cover it.
# ---------------------------------------------------------------------------
Add-MachinePath $bin
Set-DevToolsVariable 'UV_PYTHON_INSTALL_DIR' $python
Set-DevToolsVariable 'UV_PYTHON_BIN_DIR' $bin
Set-DevToolsVariable 'UV_PYTHON_DOWNLOADS' 'never'
Set-DevToolsVariable 'UV_LINK_MODE' 'hardlink'
# Keep pip from installing outside a venv (into each user's %APPDATA%) - agents tend to do that.
Set-DevToolsVariable 'PIP_REQUIRE_VIRTUALENV' '1'
# On non-UTF-8 locales (e.g. ja-JP / cp932) Python's open()/subprocess default to the ANSI code page
# -> breaks Vietnamese/CJK text. UTF-8 mode only affects Python, not the Windows locale.
Set-DevToolsVariable 'PYTHONUTF8' '1'

# ---------------------------------------------------------------------------
# 4. Shared Python. The elevated process uses its own cache, never the user-writable shared cache.
# ---------------------------------------------------------------------------
$adminCache = Join-Path $root 'admin-cache'
New-DevDir $adminCache
$env:UV_CACHE_DIR = $adminCache
$env:UV_PYTHON_CACHE_DIR = $adminCache
$env:UV_PYTHON_DOWNLOADS = 'manual'
try {
    # Resolve the newest compatible patch from the uv download catalog.
    $json = (& $uv --no-config python list $Pinned.Python --only-downloads --output-format json | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "uv python list failed (exit $LASTEXITCODE)" }
    # Parentheses: on PS 5.1 ConvertFrom-Json emits a JSON array as ONE object; this enumerates it.
    $downloads = @(($json | ConvertFrom-Json) | Where-Object { $_.implementation -eq 'cpython' -and $_.variant -eq 'default' })
    if (!$downloads.Count) { throw "uv $uvVersion has no CPython download matching $($Pinned.Python)" }
    $pythonResolved = ($downloads | Sort-Object { [version]$_.version } -Descending | Select-Object -First 1).version
    Write-Host "Python $($Pinned.Python) -> $pythonResolved"
    $pythonReady = $true
    $existingPythonVersion = $null
    foreach ($alias in @('python.exe', 'python3.exe')) {
        $exe = Join-Path $bin $alias
        if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { $pythonReady = $false; break }
        try {
            $details = (Get-CheckedOutput $exe @('-I', '-c', "import sys; print('.'.join(map(str,sys.version_info[:3]))); print(sys.base_prefix)")) -split '\r?\n'
            if ($details.Count -ne 2 -or $details[0] -notlike "$($Pinned.Python).*" -or
                !(Test-VersionAtLeast $details[0] $pythonResolved) -or $details[1] -notlike "$python\*" -or
                ($existingPythonVersion -and $details[0] -ne $existingPythonVersion)) { $pythonReady = $false; break }
            $existingPythonVersion = $details[0]
        } catch { $pythonReady = $false; break }
    }
    if ($pythonReady) {
        $pythonResolved = $existingPythonVersion
        Write-Host "Python $pythonResolved is already installed. Skipping installer."
    }
    else { Invoke-Checked $uv @('--no-config', 'python', 'install', $pythonResolved, '--default') }
} finally {
    $env:UV_PYTHON_DOWNLOADS = 'never'
    Remove-Item Env:UV_PYTHON_CACHE_DIR -ErrorAction SilentlyContinue
    # Delete the downloaded Python archive, not needed anymore.
    Get-ChildItem -LiteralPath $adminCache -Force | Remove-Item -Recurse -Force
}
$pyOut = Get-CheckedOutput (Join-Path $bin 'python.exe') @('--version')
if ($pyOut -ne "Python $pythonResolved") { throw "bin\python.exe reports '$pyOut', expected Python $pythonResolved. Check 'uv python list' / reinstall with --default." }
Write-Host $pyOut

# ---------------------------------------------------------------------------
# 5. Shared caches
# ---------------------------------------------------------------------------
if ($ShareCaches) {
    foreach ($name in $cacheDirs.Keys) { Set-DevToolsVariable $cacheDirs[$name] (Join-Path $cache $name) }
    $who = if ($Writers -eq 'AllUsers') { 'every account on this machine (incl. agent sandbox accounts)' } else { 'its members' }
    Write-Warning "Shared caches are writable by '$WritersGroup' = $who. Code running as any of them can alter packages used by the others. Never run project code elevated."
} else {
    Remove-Item Env:UV_CACHE_DIR -ErrorAction SilentlyContinue
    Write-Host 'Using default per-user caches (only the Python interpreter is shared).'
}

# ---------------------------------------------------------------------------
# 6. Windows settings: long paths, Developer Mode (symlinks for standard users)
# ---------------------------------------------------------------------------
Update-DevToolsWindows -DeveloperMode:$EnableDeveloperMode
$devKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
$devMode = (Get-ItemProperty -Path $devKey -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1
if ($ShareCaches -and !$devMode) { Write-Warning 'Developer Mode is off: Hugging Face cache cannot use symlinks and will duplicate model files. Rerun with -EnableDeveloperMode.' }

# ---------------------------------------------------------------------------
# 7. Extra tools via winget (machine scope)
# ---------------------------------------------------------------------------
Save-Marker @{ CoreInstalled = $true; UvVersion = $uvVersion; PythonVersion = $pythonResolved }
$previousState = Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
Clear-DevToolsUserRemovals @('SharedCore')
$failed = @()
$requested = @($ToolFamilies)
if ($InstallBuildTools) { $requested += 'BuildTools' }
$failedFamilies = @($previousState.FailedFamilies | Where-Object { $_ -and $_ -notin $requested })
if ($ToolFamilies.Count -or $InstallBuildTools) {
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (!$winget) { Write-Warning 'winget not found; install/update App Installer and rerun for extras.'; $failed += 'winget'; $failedFamilies += $requested }
    else {
        Update-WingetCatalog $winget.Source
        foreach ($family in $ToolFamilies) {
            foreach ($id in $DevToolsWinget[$family]) {
                Save-DevToolsOperation $root $RunContext.Operation $id
                if (!(Install-WingetPackage $winget.Source $id)) { $failed += $id; $failedFamilies += $family }
                Save-Marker
            }
        }
        if ($resolvedWingetVersions.ContainsKey('Microsoft.VisualStudioCode')) { Update-DevToolsPolicy }
        if ($resolvedWingetVersions.ContainsKey('Google.AntigravityCLI')) {
            # The shared agy executable is updated by rerunning setup.
            Set-DevToolsVariable 'AGY_CLI_DISABLE_AUTO_UPDATE' 'true'
        }
        if ($InstallBuildTools) {
            Save-DevToolsOperation $root $RunContext.Operation BuildTools
            $ok = Install-WingetPackage $winget.Source $DevToolsBuildToolsId @('--override', '--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
            Save-Marker
            if (!$ok) { $failed += 'Visual Studio Build Tools'; $failedFamilies += 'BuildTools' }
        }
    }
}

# ---------------------------------------------------------------------------
# 7b. PATH for tools whose installers don't add it; OCR language data
# ---------------------------------------------------------------------------
if ($ToolFamilies -contains 'Documents') {
    foreach ($dir in @((Join-Path $env:ProgramFiles 'LibreOffice\program'), (Join-Path $env:ProgramFiles 'Pandoc'), (Join-Path $env:ProgramFiles 'Tesseract-OCR'))) {
        if (Test-Path -LiteralPath $dir) { Update-DevToolsDocumentPath $dir }
    }
    $tessdata = Join-Path $env:ProgramFiles 'Tesseract-OCR\tessdata'
    if (Test-Path -LiteralPath $tessdata) {
        foreach ($t in $Pinned.Tessdata) {
            $lang = $t.Lang
            $file = Join-Path $tessdata "$lang.traineddata"
            $want = $t.Sha256
            $url = "https://raw.githubusercontent.com/tesseract-ocr/$($t.Repo)/$($Pinned.TessdataCommits[$t.Repo])/$lang.traineddata"
            if ((Test-Path -LiteralPath $file) -and ((Get-FileHash -LiteralPath $file).Hash -eq $want)) { continue }
            $tmp = "$file.download"
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $tmp
                if ((Get-FileHash -LiteralPath $tmp).Hash -ne $want) { throw "SHA256 mismatch" }
                Move-Item -LiteralPath $tmp -Destination $file -Force
                Write-Host "Installed Tesseract language data: $lang"
            } catch {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                Write-Warning "Tesseract language data '$lang' not installed: $($_.Exception.Message)"; $failed += "tessdata-$lang"
            }
        }
    } else {
        Write-Warning 'Tesseract not found; skipped language data.'; $failed += 'tessdata'
    }
}

# ---------------------------------------------------------------------------
# 8. System-level Git config (applies to every user and agent)
# ---------------------------------------------------------------------------
$git = Join-Path $env:ProgramFiles 'Git\cmd\git.exe'
if (($ToolFamilies -contains 'Development' -or $GitAutoCrlf -or $SharedRepoRoots.Count) -and (Test-Path -LiteralPath $git)) {
    Update-DevToolsGit $git 'core.longpaths' 'true'
    if ($GitAutoCrlf) { Update-DevToolsGit $git 'core.autocrlf' $GitAutoCrlf }
    $safeDirs = @(& $git config --system --get-all safe.directory 2>$null)
    foreach ($repoRoot in $SharedRepoRoots) {
        # '/*' matches every repo below it (Git >= 2.46).
        $pattern = ($repoRoot.TrimEnd('\', '/') -replace '\\', '/') + '/*'
        if ($safeDirs -notcontains $pattern) {
            Update-DevToolsSafeDirectory $git $pattern
            Write-Host "git safe.directory += $pattern"
        }
    }
} elseif ($ToolFamilies -contains 'Development' -or $GitAutoCrlf -or $SharedRepoRoots.Count) {
    Write-Warning 'git.exe not found; skipped system git config.'
    $failed += 'git config'; $failedFamilies += 'Development'
}

$managedFamilies = @($previousState.ToolFamilies | Where-Object { $_ })
if ($legacyFamilies) {
    # Migrate the old marker, which only tracked core and Antigravity CLI versions.
    if (Test-Path -LiteralPath $git) { $managedFamilies += 'Development' }
    if (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Tesseract-OCR\tessdata')) { $managedFamilies += 'Documents' }
    if ($previousState.AntigravityCliVersion) { $managedFamilies += 'AntigravityCLI' }
}
if (@($failed | Where-Object { $_ -like 'tessdata*' }).Count) { $failedFamilies += 'Documents' }
$completed = @(Get-DevToolsCompletedFamilies $requested $failedFamilies)
$managedFamilies = @($managedFamilies | Where-Object { $_ -notin $requested }) + $completed
$markerUpdates = @{
    UvVersion = $uvVersion; PythonVersion = $pythonResolved
    ToolFamilies = @($managedFamilies | Sort-Object -Unique)
    CoreInstalled = $true
    FailedFamilies = @($failedFamilies | Sort-Object -Unique)
}
if ($resolvedWingetVersions.ContainsKey('Google.AntigravityCLI')) { $markerUpdates['AntigravityCliVersion'] = $resolvedWingetVersions['Google.AntigravityCLI'] }
Save-Marker $markerUpdates
if ($completed.Count) { Clear-DevToolsUserRemovals $completed }
Write-Host 'Core setup complete. Every user must sign out/in (and restart agents such as Codex) to pick up environment variables and group membership.'
if ($failed.Count) {
    if ($null -eq $Failures) { throw ('Setup incomplete: ' + ($failed -join ', ')) }
    foreach ($failure in $failed) { $Failures.Add($failure) }
}
Write-Host 'Run Test-DevTools.ps1 in a NON-elevated PowerShell for each account.'
} finally { Exit-DevToolsLock $scriptLock }
