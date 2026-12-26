#Requires -Version 5.1
# Common removal helpers. User work is queued under the administrator-owned kit and runs with each user's token.
$DevToolsRoot = 'C:\DevTools'
$DevToolsRemovalQueue = Join-Path $DevToolsRoot '.user-uninstall.json'
$DevToolsRemovalRunKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
$DevToolsRemovalRunName = 'DevToolsUninstallUserTools'

function Assert-DevToolsRoot {
    $item = Get-Item -LiteralPath $DevToolsRoot -Force
    if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe DevTools root: $DevToolsRoot" }
    $owner = (Get-Acl -LiteralPath $DevToolsRoot).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin @('S-1-5-32-544', 'S-1-5-18') -or !(Test-Path -LiteralPath (Join-Path $DevToolsRoot '.devtools-managed') -PathType Leaf)) { throw 'A trusted DevTools installation was not found.' }
}

function Get-DevToolsChildPath([string]$Base, [string]$Relative, [switch]$AllowLeafLink) {
    $basePath = [IO.Path]::GetFullPath($Base).TrimEnd('\')
    $path = [IO.Path]::GetFullPath((Join-Path $basePath $Relative))
    if (!$path.StartsWith($basePath + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Path escapes its intended directory: $path" }
    # Never traverse a junction/symlink in a path selected for deletion or configuration editing.
    $parent = $path
    while ($parent -and $parent.StartsWith($basePath, [StringComparison]::OrdinalIgnoreCase)) {
        $item = Get-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !($AllowLeafLink -and $parent -ieq $path -and !$item.PSIsContainer)) { throw "Linked path requires manual inspection: $parent" }
        if ($parent -ieq $basePath) { break }
        $parent = Split-Path $parent -Parent
    }
    return $path
}

function Remove-DevToolsFile([string]$Base, [string]$Relative) {
    # uv aliases in the trusted bin directory may be file symlinks; delete the link itself.
    $path = Get-DevToolsChildPath $Base $Relative -AllowLeafLink:($Base -ieq $DevToolsRoot)
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($item -and !$item.PSIsContainer) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.File]::Delete($path) }
        else { Remove-Item -LiteralPath $path -Force }
    }
}

function Remove-DevToolsDirectory([string]$Base, [string]$Relative) {
    $path = Get-DevToolsChildPath $Base $Relative
    if (!(Test-Path -LiteralPath $path -PathType Container)) { return }
    # The managed directory is fixed and administrator-owned. Check descendants without following links.
    $directories = [Collections.Generic.Stack[string]]::new()
    $directories.Push($path)
    while ($directories.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($directories.Pop()) -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                if ($item.PSIsContainer) { [IO.Directory]::Delete($item.FullName, $false) }
                else { [IO.File]::Delete($item.FullName) }
            } elseif ($item.PSIsContainer) { $directories.Push($item.FullName) }
        }
    }
    Remove-Item -LiteralPath $path -Recurse -Force
}

function Remove-DevToolsManagedBlock([string]$Base, [string]$Relative) {
    $path = Get-DevToolsChildPath $Base $Relative
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $begin = '<!-- BEGIN DevTools shared environment (managed by C:\DevTools\setup\Install-AgentInstructions.ps1; edit agent-instructions.md there) -->'
    $end = '<!-- END DevTools shared environment -->'
    $old = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    $pattern = '(?s)\r?\n?' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end) + '\r?\n?'
    $new = [regex]::Replace($old, $pattern, "`r`n")
    if ($old -ceq $new) { return }
    if (!$new.Trim()) { Remove-Item -LiteralPath $path -Force }
    else { [IO.File]::WriteAllText($path, $new, [Text.UTF8Encoding]::new($false)) }
}

function Get-DevToolsUserRemovals {
    if (Test-Path -LiteralPath $DevToolsRemovalQueue -PathType Leaf) {
        $queue = Get-Content -LiteralPath $DevToolsRemovalQueue -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($queue.Version -ne 1) { throw 'Unsupported pending user uninstall format.' }
        $queue.Operations | Where-Object { $_ }
    }
}

function Set-DevToolsUserRemovals([AllowEmptyCollection()][object[]]$Operations) {
    Assert-DevToolsRoot
    if (!$Operations.Count) {
        Remove-ItemProperty -LiteralPath $DevToolsRemovalRunKey -Name $DevToolsRemovalRunName -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $DevToolsRemovalQueue -Force -ErrorAction SilentlyContinue
        return
    }
    $helper = Join-Path $DevToolsRoot 'setup\Uninstall-UserTools.ps1'
    if (!(Test-Path -LiteralPath $helper -PathType Leaf)) { throw "Missing user uninstall helper: $helper" }
    $tmp = Join-Path $DevToolsRoot ('user-uninstall-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        [ordered]@{ Version = 1; Operations = @($Operations) } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $DevToolsRemovalQueue -Force
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $command = '"{0}" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}"' -f $powershell, $helper
    if (!(Test-Path -LiteralPath $DevToolsRemovalRunKey)) { New-Item -Path $DevToolsRemovalRunKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $DevToolsRemovalRunKey -Name $DevToolsRemovalRunName -Value $command -PropertyType String -Force | Out-Null
}

function Clear-DevToolsUserRemovals([string[]]$Families) {
    if (!(Test-Path -LiteralPath $DevToolsRemovalQueue -PathType Leaf)) { return }
    Assert-DevToolsRoot
    $pending = @(Get-DevToolsUserRemovals)
    $remaining = @($pending | Where-Object { $_.Family -notin $Families })
    if ($remaining.Count -ne $pending.Count) { Set-DevToolsUserRemovals $remaining }
}

function Get-DevToolsProfileSids {
    Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' | ForEach-Object {
        $sid = $_.PSChildName
        if ($sid -notmatch '^S-1-(5-21|12-1)-') { return }
        $profile = [Environment]::ExpandEnvironmentVariables([string](Get-ItemProperty -LiteralPath $_.PSPath).ProfileImagePath)
        if ($profile -and (Test-Path -LiteralPath $profile -PathType Container)) { $sid }
    }
}

function Invoke-DevToolsConsoleTask([string]$TaskName, [string]$ScriptPath, [string]$Description, [switch]$Repair) {
    $user = (Get-CimInstance -ClassName Win32_ComputerSystem -Property UserName).UserName
    if (!$user) {
        if ($Repair) { Write-Host "$Description can be run after signing in to Windows." }
        else { Write-Host "$Description will run at the next user sign-in." }
        return
    }
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task.State -in @('Running', 'Queued')) { Write-Host "$Description is already running."; return }
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $ScriptPath
    if ($Repair) { $arguments += ' -Repair' }
    $action = New-ScheduledTaskAction -Execute $powershell -Argument $arguments -WorkingDirectory $DevToolsRoot
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 60)
    Register-ScheduledTask -TaskPath '\' -TaskName $TaskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    try {
        Write-Host "$Description for $user..."
        $started = Get-Date
        Start-ScheduledTask -TaskPath '\' -TaskName $TaskName
        $deadline = $started.AddMinutes(3)
        do {
            Start-Sleep -Seconds 2
            $task = Get-ScheduledTask -TaskPath '\' -TaskName $TaskName
            $info = Get-ScheduledTaskInfo -TaskPath '\' -TaskName $TaskName
            $finished = $info.LastRunTime -ge $started.AddSeconds(-2) -and $task.State -notin @('Running', 'Queued')
        } until ($finished -or (Get-Date) -ge $deadline)
        if (!$finished) { Write-Host "$Description is continuing in the user session."; return }
        if ($info.LastTaskResult -ne 0) { throw "$Description returned $($info.LastTaskResult). See the user's DevTools logs in LocalAppData." }
        Write-Host "$Description completed for $user."
    } finally {
        $task = Get-ScheduledTask -TaskPath '\' -TaskName $TaskName -ErrorAction SilentlyContinue
        if ($task -and $task.State -notin @('Running', 'Queued')) { Unregister-ScheduledTask -TaskPath '\' -TaskName $TaskName -Confirm:$false }
    }
}
