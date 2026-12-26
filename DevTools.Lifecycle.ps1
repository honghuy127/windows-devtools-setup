#Requires -Version 5.1
# Loaded by DevTools.State.psm1. The mutex is recursive for nested script calls.
function Enter-DevToolsLock {
    $mutex = [Threading.Mutex]::new($false, 'Global\WindowsDevToolsSetup-v1')
    try {
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { throw 'Another DevTools maintenance operation is running.' }
        return $mutex
    } catch { $mutex.Dispose(); throw }
}

function Exit-DevToolsLock($Mutex) {
    try { $Mutex.ReleaseMutex() } finally { $Mutex.Dispose() }
}

function Start-DevToolsOperation($Root, $Kind, $Components, $Options) {
    $path = Join-Path $Root '.operation.json'
    $plan = @($Components | Sort-Object -Unique)
    $signature = ConvertTo-Json -InputObject @($Kind, $plan, $Options) -Depth 6 -Compress
    if (Test-Path -LiteralPath $path) {
        $old = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($old.Version -ne 1 -or $old.Id -notmatch '^[0-9a-f]{32}$') { throw 'Invalid operation journal. Review .operation.json.' }
        if ($old.Status -in 'Running','RecoveryRequired') {
            if ($old.Signature -cne $signature) {
                Write-Warning "Interrupted $($old.Kind) of $($old.Components -join ', '). Retry the same selection or review .operation.json before archiving it."
                return
            }
            Write-Host "Retrying $Kind from $($old.Step). Previously verified packages are checked again."
            $old.Status = 'Running'
            $old.Attempt++
            Write-DevToolsState $path $old
            return $old
        }
        Write-DevToolsState (Join-Path $Root '.operation.previous.json') $old
    }
    $op = [pscustomobject]@{
        Version = 1; Id = [guid]::NewGuid().ToString('N'); Kind = $Kind; Signature = $signature; Components = $plan
        Started = [DateTime]::UtcNow.ToString('o'); Attempt = 1; Step = 'Start'
        Status = 'Running'; Completed = @(); Issues = @(); Restart = $false
    }
    Write-DevToolsState $path $op
    return $op
}

function Save-DevToolsOperation($Root, $Operation, $Step, $Status = 'Running', $Issues = @()) {
    if (!$Operation) { return }
    $Operation.Step = $Step
    $Operation.Status = $Status
    $Operation.Issues = @($Issues | ForEach-Object { [string]$_ })
    Write-DevToolsState (Join-Path $Root '.operation.json') $Operation
}

function Backup-DevToolsMarker($Path, $State) {
    if ($State -and [int]$State.SchemaVersion -gt 3) { throw 'This kit cannot modify a newer marker.' }
    if ($State -and $State.SchemaVersion -ne 3 -and !(Test-Path -LiteralPath "$Path.before-v3")) {
        [IO.File]::Copy($Path, "$Path.before-v3", $false)
    }
}

function Get-DevToolsPackages($Catalog, $BuildId, $State, [scriptblock]$Query) {
    foreach ($family in @($Catalog.Keys) + 'BuildTools') {
        $ids = if ($family -eq 'BuildTools') { $BuildId } else { $Catalog[$family] }
        foreach ($id in $ids) {
            $absent = $false
            $versions = @(& $Query $id ([ref]$absent))
            $status = if ($versions.Count) { 'Installed' } elseif ($absent) { 'Missing' } else { 'Unverified' }
            $origin = if ($State.AdoptedPackages -contains $id) { 'Adopted' }
                elseif ($State.OwnedPackages -contains $id) { 'Managed' }
                elseif ($State.PreExistingPackages -contains $id) { 'PreExisting' }
                else { 'Unknown' }
            [pscustomobject]@{ Family = $family; Id = $id; Status = $status; Ownership = $origin; Version = $versions -join ', ' }
        }
    }
}

function Update-DevToolsOwnership($State, $Rows, [string[]]$AdoptPackages) {
    foreach ($id in $AdoptPackages) {
        if (!($Rows | Where-Object { $_.Id -eq $id -and $_.Status -eq 'Installed' })) {
            throw "Cannot adopt $id without an exact installed catalog match."
        }
    }
    $missing = @($Rows | Where-Object Status -eq Missing | ForEach-Object Id)
    foreach ($field in 'OwnedPackages','AdoptedPackages','PreExistingPackages') {
        $values = @($State.$field | Where-Object { $_ -and $_ -notin $missing })
        if ($field -eq 'PreExistingPackages') { $values = @($values | Where-Object { $_ -notin $AdoptPackages }) }
        else { $values += @($AdoptPackages | Where-Object { $_ }) }
        $State | Add-Member -NotePropertyName $field -NotePropertyValue @($values | Sort-Object -Unique) -Force
    }
    if ($State.SchemaVersion -lt 3) { $State | Add-Member -NotePropertyName LegacyPaths -NotePropertyValue $true -Force }
    if (!$State.SchemaVersion) { $State | Add-Member -NotePropertyName LegacySettings -NotePropertyValue $true -Force }
    $State | Add-Member -NotePropertyName SchemaVersion -NotePropertyValue 3 -Force
}
