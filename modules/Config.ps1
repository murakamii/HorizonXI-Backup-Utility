Set-StrictMode -Version Latest

function Get-HXToolsRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-HXConfig {
    $configPath = Join-Path (Get-HXToolsRoot) 'config.json'
    if (-not (Test-Path $configPath)) {
        throw "config.json not found at $configPath. Run 'hxtools init' to create one."
    }
    $raw = Get-Content -Raw -Path $configPath
    $cfg = $raw | ConvertFrom-Json
    return $cfg
}

function Get-HXAddonsRegistry {
    $path = Join-Path (Get-HXToolsRoot) 'addons.json'
    if (-not (Test-Path $path)) {
        throw "addons.json not found at $path"
    }
    return (Get-Content -Raw -Path $path | ConvertFrom-Json)
}

function Get-HXStatePath {
    return (Join-Path (Get-HXToolsRoot) 'state.json')
}

function Get-HXState {
    # Always returns a hashtable of the form @{ addons = @{ <name> = @{ sha=...; checked_at=...; url=... } } }
    $path = Get-HXStatePath
    if (-not (Test-Path $path)) {
        return @{ addons = @{} }
    }
    $raw = Get-Content -Raw -Path $path
    if ([string]::IsNullOrWhiteSpace($raw)) { return @{ addons = @{} } }
    $obj = $raw | ConvertFrom-Json

    $addons = @{}
    if ($obj.PSObject.Properties.Match('addons').Count -gt 0 -and $null -ne $obj.addons) {
        foreach ($prop in $obj.addons.PSObject.Properties) {
            $val = $prop.Value
            $entry = @{}
            foreach ($p in $val.PSObject.Properties) { $entry[$p.Name] = $p.Value }
            $addons[$prop.Name] = $entry
        }
    }
    return @{ addons = $addons }
}

function Save-HXState {
    param([Parameter(Mandatory)] $State)
    $path = Get-HXStatePath
    $json = $State | ConvertTo-Json -Depth 10
    $json | Out-File -FilePath $path -Encoding utf8 -NoNewline
}
