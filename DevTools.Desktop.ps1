#Requires -Version 5.1
function Get-DevToolsProvisionedPackage([string]$Package) {
    Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $Package |
        Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
}
function Read-DevToolsMsixIdentity([string]$Path) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $zip.GetEntry('AppxManifest.xml')
        if (!$entry) { $entry = $zip.GetEntry('AppxMetadata/AppxBundleManifest.xml') }
        $reader = [IO.StreamReader]::new($entry.Open())
        try { [xml]$manifest = $reader.ReadToEnd() } finally { $reader.Close() }
    } finally { $zip.Dispose() }
    $manifest.DocumentElement.Identity
}

function Save-DevToolsAppData($Local, $Source, $Family, $OperationId, $Name) {
    $destination = Get-DevToolsChildPath $local "DevTools\UninstallBackups\$Family\$OperationId\$Name"
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    # Preserve the package's file-based settings/data before Windows removes its container.
    # Never follow directory junctions or symbolic links out of the application data directory.
    $robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    & $robocopy $Source $destination /E /COPY:DAT /DCOPY:DAT /XJ /SL /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Host
    if ($LASTEXITCODE -ge 8) { throw "Could not back up $Family data (robocopy exit $LASTEXITCODE). Close the app and retry before uninstalling." }
    return $destination
}
