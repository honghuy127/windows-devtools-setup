#Requires -Version 5.1
# A passive snapshot. Never execute installed packages or print setting values, account IDs or signatures.
function New-DiagnosticRow($Area, $Name, $Status, [string]$Detail = '') {
    [pscustomobject][ordered]@{ Area = $Area; Name = $Name; Status = $Status; Detail = $Detail }
}

function Measure-DiagnosticDirectory($Path) {
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($Path)
    $total = 0L
    while ($stack.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($stack.Pop()) -Force -ErrorAction Stop) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($item.PSIsContainer) { $stack.Push($item.FullName) }
            else { $total += $item.Length }
        }
    }
    return $total
}

function Get-DevToolsHealth($Root, $State, [switch]$IncludeCacheSize) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $core = !$State.PSObject.Properties['CoreInstalled'] -or $State.CoreInstalled
    $expected = [ordered]@{}
    if ($core) {
        foreach ($name in 'uv','python','python3') {
            $file = Join-Path $Root "bin\$name.exe"
            $version = if ($name -eq 'uv') { $State.UvVersion } else { $State.PythonVersion }
            $status = if (Test-Path -LiteralPath $file -PathType Leaf) { 'Present' } else { 'Missing' }
            New-DiagnosticRow Core $name $status "Recorded version $version"
        }
        $expected.UV_PYTHON_INSTALL_DIR = Join-Path $Root 'python'
        $expected.UV_PYTHON_BIN_DIR = Join-Path $Root 'bin'
        $expected.UV_PYTHON_DOWNLOADS = 'never'
        $expected.UV_LINK_MODE = 'hardlink'
        $expected.PIP_REQUIRE_VIRTUALENV = '1'
        $expected.PYTHONUTF8 = '1'
        if ($State.ShareCaches) { $expected += Get-DevToolsCacheMap $Root }
    } else { New-DiagnosticRow Core SharedCore Removed }
    foreach ($family in $State.FailedFamilies) { New-DiagnosticRow Setup $family Incomplete }
    if ($State.AntigravityCliVersion) { $expected.AGY_CLI_DISABLE_AUTO_UPDATE = 'true' }
    $agent = Join-Path $Root 'envs\agent\Scripts\python.exe'
    if (Test-Path -LiteralPath $agent -PathType Leaf) {
        New-DiagnosticRow Agent AgentEnv Present
        $expected.DEVTOOLS_AGENT_PYTHON = $agent
        try {
            $packages = Get-DevToolsChildPath $Root 'envs\agent\Lib\site-packages'
            foreach ($dir in Get-ChildItem -LiteralPath $packages -Filter '*.dist-info' -Directory -ErrorAction Stop) {
                if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                $base = $dir.Name -replace '\.dist-info$',''
                $parts = $base -split '-(?=\d)',2
                New-DiagnosticRow Python $parts[0] Installed $parts[1]
            }
        } catch { New-DiagnosticRow Python Packages Unverified }
    } elseif ($State.AgentEnvInstalled) { New-DiagnosticRow Agent AgentEnv Missing }
    else { New-DiagnosticRow Agent AgentEnv Absent }
    foreach ($key in $expected.Keys) {
        $status = if ([Environment]::GetEnvironmentVariable($key,'Machine') -ine $expected[$key]) { 'MachineDrift' }
            elseif ([Environment]::GetEnvironmentVariable($key,'Process') -ine $expected[$key]) { 'SessionDrift' }
            else { 'Matches' }
        New-DiagnosticRow Environment $key $status
    }
    if ($State.ShareCaches) {
        $membership = if (!$State.WritersSid) { 'Unverified' }
            elseif ($identity.Groups.Value -contains $State.WritersSid) { 'Member' } else { 'NonMember' }
        New-DiagnosticRow Cache Writers $membership $State.WritersMode
        foreach ($path in @((Get-DevToolsCacheMap $Root).Values) + (Join-Path $Root 'models')) {
            $relative = $path.Substring($Root.TrimEnd('\').Length + 1)
            try {
                $safe = Get-DevToolsChildPath $Root $relative
                if (!(Test-Path -LiteralPath $safe -PathType Container)) { New-DiagnosticRow Cache $relative Missing; continue }
                $size = if ($IncludeCacheSize) { "$(Measure-DiagnosticDirectory $safe) bytes" } else { '' }
                New-DiagnosticRow Cache $relative Present $size
            } catch { New-DiagnosticRow Cache $relative Unverified }
        }
    } else { New-DiagnosticRow Cache Mode Private }
    foreach ($kind in 'Desktop','Operation','Queue','Settings') {
        $files = @{ Desktop = '.desktop-apps.json'; Operation = '.operation.json'; Queue = '.user-uninstall.json'; Settings = '.settings.json' }
        $file = Join-Path $Root $files[$kind]
        if (!(Test-Path -LiteralPath $file)) { New-DiagnosticRow $kind Record Absent; continue }
        try {
            $record = Read-DevToolsState $file $kind
            switch ($kind) {
                Desktop {
                    $apps = @(@($record.Packages) + @($record.RequestedPackages) | Where-Object { $_ } | Sort-Object -Unique)
                    foreach ($package in $apps) {
                        $status = if ($record.Packages -contains $package) { 'Provisioned' } else { 'Requested' }
                        $registration = 'Registration unverified'
                        if ($package -in 'Claude','OpenAI.Codex' -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
                            try {
                                $registration = if (Get-AppxPackage -Name $package -ErrorAction Stop) { 'Registered for this user' } else { 'Missing for this user' }
                            } catch { $registration = 'Registration unverified' }
                        }
                        New-DiagnosticRow Desktop $package $status $registration
                    }
                    if ($record.AntigravityApp) { New-DiagnosticRow Desktop Antigravity Requested $record.AntigravityInstallerVersion }
                    foreach ($failed in $record.FailedPackages) { New-DiagnosticRow Desktop $failed Incomplete }
                }
                Operation {
                    New-DiagnosticRow Operation $record.Kind $record.Status "Step $($record.Step), attempt $($record.Attempt)"
                    if ($record.Restart) { New-DiagnosticRow Operation Restart Requested }
                }
                Queue {
                    $done = Get-ItemProperty -LiteralPath 'HKCU:\Software\DevTools\UserUninstall' -ErrorAction SilentlyContinue
                    foreach ($op in $record.Operations) {
                        $status = if ($op.Sids -notcontains $identity.User.Value) { 'OtherProfiles' }
                            elseif ($done.($op.Family) -eq $op.Id) { 'Completed' } else { 'Pending' }
                        New-DiagnosticRow Queue $op.Family $status
                    }
                }
                Settings { New-DiagnosticRow Settings Journal Valid "$($record.Entries.Count) tracked settings" }
            }
        } catch { New-DiagnosticRow $kind Record Unreadable }
    }
}
