#Requires -Version 5.1
# Registry snapshots retain value kind, unexpanded text, and absence.
function Update-DevToolsRegistry($Family, $KeyPath, $Property, $Kind, $Desired, [switch]$Restore) {
    $label = "Registry.$Property"
    $read = {
        if (Test-Path -LiteralPath $KeyPath) {
            $key = Get-Item -LiteralPath $KeyPath
            if ($key.GetValueNames() -contains $Property) {
                $type = $key.GetValueKind($Property).ToString()
                if ($type -notin 'String','ExpandString','DWord') { throw "Unsupported registry type for $Property" }
                $raw = $key.GetValue($Property, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                return "$type|$raw"
            }
        }
    }
    $write = {
        param($v)
        if ($null -eq $v) { Remove-ItemProperty -LiteralPath $KeyPath -Name $Property -ErrorAction Stop; return }
        $type, $raw = $v -split '\|',2
        if ($type -eq 'DWord') { $raw = [int]$raw }
        if (!(Test-Path -LiteralPath $KeyPath)) { New-Item -Path $KeyPath -Force | Out-Null }
        New-ItemProperty -LiteralPath $KeyPath -Name $Property -PropertyType $type -Value $raw -Force -ErrorAction Stop | Out-Null
    }
    if ($Restore) { Restore-DevToolsSetting $label $read $write }
    else { Set-DevToolsSetting $Family $label "$Kind|$Desired" $read $write }
}

function Update-DevToolsWindows([switch]$DeveloperMode, [switch]$Restore) {
    Update-DevToolsRegistry SharedCore 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' LongPathsEnabled DWord 1 -Restore:$Restore
    if ($DeveloperMode -or $Restore) {
        Update-DevToolsRegistry SharedCore 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' AllowDevelopmentWithoutDevLicense DWord 1 -Restore:$Restore
    }
}

function Update-DevToolsSafeDirectory($Exe, $Pattern, [switch]$Restore) {
    $read = {
        $values = @(& $Exe config --system --get-all safe.directory)
        if ($LASTEXITCODE -notin 0,1) { throw 'Cannot read safe.directory' }
        return @($values | Where-Object { $_ -ceq $Pattern }).Count
    }
    $write = {
        param($v)
        if ($v -eq 1) { & $Exe config --system --add safe.directory $Pattern }
        else { & $Exe config --system --fixed-value --unset safe.directory $Pattern }
        if ($LASTEXITCODE) { throw "Failed to update safe.directory $Pattern" }
    }
    if ($Restore) { Restore-DevToolsSetting "SafeDirectory.$Pattern" $read $write }
    elseif ((& $read) -eq 0) { Set-DevToolsSetting Development "SafeDirectory.$Pattern" 1 $read $write }
}

function Get-DevToolsPathPositions($Raw, $Dir) {
    $parts = $Raw.Split(';')
    $hits = @(for ($i = 0; $i -lt $parts.Length; $i++) {
        if ($parts[$i].TrimEnd('\') -ieq $Dir.TrimEnd('\')) {
            [ordered]@{ Index = $i; Text = $parts[$i] }
        }
    })
    ConvertTo-Json -InputObject $hits -Compress
}

function Set-DevToolsPathPositions($Raw, $Dir, $Positions) {
    $entries = [Collections.Generic.List[string]]::new()
    foreach ($p in $Raw.Split(';')) {
        if ($p.TrimEnd('\') -ine $Dir.TrimEnd('\')) { $entries.Add($p) }
    }
    foreach ($item in ($Positions | ConvertFrom-Json)) {
        $entries.Insert([Math]::Min([int]$item.Index,$entries.Count), $item.Text)
    }
    return $entries -join ';'
}

function Update-DevToolsPathEntry($Family, $Dir, $Before, [bool]$Present, [switch]$Restore) {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    try {
        $readRaw = { $key.GetValue('Path','',[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
        $read = { Get-DevToolsPathPositions (& $readRaw) $Dir }
        $write = {
            param($v)
            $updated = Set-DevToolsPathPositions (& $readRaw) $Dir $v
            $key.SetValue('Path', $updated, $key.GetValueKind('Path'))
        }
        if ($Restore) { Restore-DevToolsSetting "DedicatedPath.$Dir" $read $write }
        else {
            $raw = & $readRaw
            $updated = Get-DevToolsPath $raw $Dir $Before $Present
            $positions = Get-DevToolsPathPositions $updated $Dir
            Set-DevToolsSetting $Family "DedicatedPath.$Dir" $positions $read $write
        }
    } finally { $key.Close() }
}

function Update-DevToolsMembership($Group, $MemberSid, [bool]$Present, [switch]$Restore) {
    $label = "Membership.$($Group.SID.Value).$MemberSid"
    $read = { @(Get-LocalGroupMember -Group $Group | ForEach-Object { $_.SID.Value }) -contains $MemberSid }
    $write = {
        param($v)
        if ($v) { Add-LocalGroupMember -Group $Group -Member $MemberSid -ErrorAction Stop }
        else { Remove-LocalGroupMember -Group $Group -Member $MemberSid -ErrorAction Stop }
    }
    if ($Restore) { Restore-DevToolsSetting $label $read $write }
    else { Set-DevToolsSetting SharedCore $label $Present $read $write }
}

function Restore-DevToolsWriters($State) {
    if (!$State.ShareCaches -or !$State.WritersSid) { return }
    $group = Get-LocalGroup -Name $State.WritersGroup -ErrorAction SilentlyContinue
    if (!$group -or $group.SID.Value -ne $State.WritersSid) { return }
    $prefix = "Membership.$($State.WritersSid)."
    foreach ($entry in (Get-DevToolsJournal).Entries) {
        if ($entry.Name.StartsWith($prefix)) {
            Update-DevToolsMembership $group $entry.Name.Substring($prefix.Length) $false -Restore
        }
    }
    if ($State.CreatedGroupSid -eq $group.SID.Value -and !(Get-LocalGroupMember -Group $group -ErrorAction Stop)) {
        Remove-LocalGroup -SID $group.SID -ErrorAction Stop
    }
}
