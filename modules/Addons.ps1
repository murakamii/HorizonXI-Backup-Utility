Set-StrictMode -Version Latest

function Get-LoadedAddonsFromDefaultTxt {
    param(
        [Parameter(Mandatory)] [string] $InstallRoot,
        [switch] $IncludePlugins
    )

    $scriptPath = Join-Path $InstallRoot 'scripts\default.txt'
    if (-not (Test-Path $scriptPath)) {
        throw "default.txt not found at $scriptPath"
    }

    $lines = Get-Content -Path $scriptPath
    $addons = New-Object System.Collections.Generic.List[string]
    $plugins = New-Object System.Collections.Generic.List[string]

    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed.StartsWith('#')) { continue }

        if ($trimmed -match '^/addon\s+load\s+(\S+)') {
            $addons.Add($matches[1])
        }
        elseif ($IncludePlugins -and $trimmed -match '^/load\s+(\S+)') {
            $name = $matches[1]
            # Skip 'addons' which is the addon-loader plugin itself
            if ($name -ne 'addons') {
                $plugins.Add($name)
            }
        }
    }

    return [PSCustomObject]@{
        Addons  = $addons.ToArray()
        Plugins = $plugins.ToArray()
    }
}

function Resolve-AddonRegistryEntry {
    param(
        [Parameter(Mandatory)] [string] $AddonName,
        [Parameter(Mandatory)] $Registry
    )

    $target = $AddonName.ToLowerInvariant()

    # Exact case-insensitive name match
    foreach ($entry in $Registry.addons) {
        if ($entry.name.ToLowerInvariant() -eq $target) {
            return $entry
        }
    }

    # Fuzzy match: strip parenthetical qualifiers like "Chains (Sippius)"
    foreach ($entry in $Registry.addons) {
        $bare = ($entry.name -replace '\s*\(.+?\)\s*$', '').ToLowerInvariant()
        if ($bare -eq $target) {
            return $entry
        }
    }

    # Last resort: URL path tail match (e.g., addon name appears as last URL segment)
    foreach ($entry in $Registry.addons) {
        $tail = ($entry.url -split '/' | Select-Object -Last 1).ToLowerInvariant()
        # Strip .lua / .dll suffixes
        $tail = $tail -replace '\.(lua|dll)$', ''
        if ($tail -eq $target) {
            return $entry
        }
    }

    return $null
}

function Get-InstalledAddonFolders {
    param([Parameter(Mandatory)] [string] $InstallRoot)
    $addonsDir = Join-Path $InstallRoot 'addons'
    if (-not (Test-Path $addonsDir)) { return @() }
    return Get-ChildItem -Path $addonsDir -Directory | Select-Object -ExpandProperty Name
}
