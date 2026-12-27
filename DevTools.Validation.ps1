#Requires -Version 5.1
# Read only the documented JSON shapes. Unknown additional fields are allowed.
function Read-DevToolsState([string]$Path, [ValidateSet('Marker','Operation','Settings','Queue','Desktop')][string]$Kind) {
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
    if ($raw -notmatch '^\s*\{') { throw "Expected a JSON object in $Path" }
    try { $data = $raw | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Invalid JSON in $Path. Inspect the file or its backup before retrying." }
    $lists = @()
    $flags = @()
    if ($Kind -in 'Operation','Queue','Settings' -and $data.Version -ne 1) {
        throw "Unsupported $Kind format in $Path"
    }
    switch ($Kind) {
        Marker {
            if ($data.PSObject.Properties['SchemaVersion'] -and $data.SchemaVersion -notin 1,2,3) {
                throw "Unsupported marker version in $Path"
            }
            if ($data.ShareCaches -isnot [bool]) { throw "Invalid or missing ShareCaches in $Path" }
            $flags = 'CoreInstalled','RequireBrowser','RequireSymlink','AgentEnvInstalled','LegacyPaths','LegacySettings','AgentInstructions'
            $lists = 'OwnedPackages','PreExistingPackages','AdoptedPackages','ToolFamilies','FailedFamilies'
        }
        Operation {
            if ($data.Id -notmatch '^[0-9a-f]{32}$' -or $data.Kind -notin 'Install','Uninstall' -or
                $data.Status -notin 'Running','RecoveryRequired','Completed','Partial' -or
                $data.Attempt -lt 1 -or !$data.Signature -or $data.Components -isnot [array] -or $data.Completed -isnot [array]) {
                throw "Invalid operation journal in $Path"
            }
            $lists = 'Components','Completed','Issues'
            $flags = @('Restart')
            foreach ($family in $data.Completed) {
                if ($family -notin $data.Components) { throw "Unexpected completed family in $Path" }
            }
        }
        Queue {
            if ($data.Operations -isnot [array]) { throw "Invalid removal list in $Path" }
            foreach ($item in $data.Operations) {
                if (!$item.Family -or $item.Id -notmatch '^[0-9a-f]{32}$' -or
                    $item.Sids -isnot [array] -or $item.RemoveSettings -isnot [bool]) {
                    throw "Invalid queued operation in $Path"
                }
            }
        }
        Settings {
            if ($data.Entries -isnot [array]) { throw "Invalid settings list in $Path" }
            $names = @{}
            foreach ($entry in $data.Entries) {
                if (!$entry.Name -or $names.ContainsKey($entry.Name) -or !$entry.PSObject.Properties['Original'] -or !$entry.PSObject.Properties['Applied']) {
                    throw "Invalid or duplicate settings entry in $Path"
                }
                $names[$entry.Name] = $true
            }
        }
        Desktop {
            $lists = 'RequestedPackages','Packages','FailedPackages'
            $flags = @('AntigravityApp')
        }
    }
    foreach ($key in $flags) {
        if ($data.PSObject.Properties[$key] -and $data.$key -isnot [bool]) { throw "Invalid $key in $Path" }
    }
    foreach ($key in $lists) {
        if (!$data.PSObject.Properties[$key]) { continue }
        if ($data.$key -isnot [array]) { throw "Expected array for $key in $Path" }
        foreach ($value in $data.$key) {
            if ($value -isnot [string] -or !$value.Trim()) { throw "Invalid $key entry in $Path" }
        }
    }
    return $data
}
