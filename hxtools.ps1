#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Position=0)]
    [ValidateSet('backup', 'check-updates', 'list-addons', 'list-backups', 'show-config', 'set-addon-url', 'remove-addon-url', 'test-toast', 'help', IgnoreCase=$true)]
    [string] $Command = 'help',

    [Parameter(ValueFromRemainingArguments=$true)]
    [string[]] $Args
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'HorizonXITools.psm1') -Force

function Show-Help {
    Write-Host ""
    Write-Host "horizonxi-tools - backup and addon update checker for HorizonXI" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Usage:" -ForegroundColor Yellow
    Write-Host '  .\hxtools.ps1 <command> [options]'
    Write-Host ""
    Write-Host "Commands:" -ForegroundColor Yellow
    Write-Host '  backup [-Label <name>]            Create a timestamped zip of configured paths'
    Write-Host '  check-updates                     Check GitHub for new commits in loaded addons'
    Write-Host '  list-addons                       Show addons in default.txt and their registry status'
    Write-Host '  list-backups                      Show existing backup archives'
    Write-Host '  show-config                       Print the current configuration'
    Write-Host '  set-addon-url <name> <url>        Register a GitHub URL for an unlisted addon'
    Write-Host '  remove-addon-url <name>           Remove a custom URL'
    Write-Host '  test-toast                        Fire a sample toast notification'
    Write-Host '  help                              Show this message'
    Write-Host ""
    Write-Host "Configuration: edit config.json next to this script." -ForegroundColor DarkGray
    Write-Host ""
}

function Show-Config {
    $cfg = Get-HXConfig
    Write-Host ""
    Write-Host "Config: $(Join-Path $PSScriptRoot 'config.json')" -ForegroundColor Cyan
    $cfg | ConvertTo-Json -Depth 10 | Write-Host
}

function Show-Addons {
    $cfg = Get-HXConfig
    $loaded = Get-LoadedAddonsFromDefaultTxt -InstallRoot $cfg.install_root -IncludePlugins:([bool]$cfg.updates.include_plugins)
    $registry = Get-HXAddonsRegistry
    $installed = Get-InstalledAddonFolders -InstallRoot $cfg.install_root
    $ignoreSet = Get-HXIgnoreSet -Config $cfg
    $customUrls = Get-HXCustomUrls -Config $cfg

    Write-Host ""
    Write-Host "Loaded addons (from default.txt):" -ForegroundColor Cyan
    Write-Host ""

    $rows = foreach ($name in $loaded.Addons) {
        $isIgnored = $ignoreSet.ContainsKey($name.ToLowerInvariant())
        $entry = $null
        $url = ''
        $regLabel = ''
        $kind = '-'

        if ($customUrls.ContainsKey($name)) {
            $url = $customUrls[$name]
            $regLabel = '(custom_urls)'
            $ref = ConvertTo-GitHubRef -Url $url
            $kind = if ($ref) { 'github' } else { 'other' }
        }
        else {
            $entry = Resolve-AddonRegistryEntry -AddonName $name -Registry $registry
            if ($entry) {
                $url = $entry.url
                $regLabel = $entry.name
                $ref = ConvertTo-GitHubRef -Url $entry.url
                $kind = if ($ref) { 'github' } else { 'other' }
            }
            else {
                $regLabel = '(not in registry)'
            }
        }

        $folderExists = ($installed -contains $name) -or @($installed | Where-Object { $_.ToLowerInvariant() -eq $name.ToLowerInvariant() }).Count -gt 0

        [PSCustomObject]@{
            Name      = $name
            Installed = if ($folderExists) { 'yes' } else { 'NO' }
            Ignored   = if ($isIgnored) { 'yes' } else { '' }
            Registry  = $regLabel
            Source    = $kind
            Url       = $url
        }
    }
    $rows | Format-Table -AutoSize

    if ($cfg.updates.include_plugins -and $loaded.Plugins.Count -gt 0) {
        Write-Host ""
        Write-Host "Loaded plugins (from default.txt):" -ForegroundColor Cyan
        $loaded.Plugins | ForEach-Object { Write-Host "  $_" }
    }
}

function Show-Backups {
    $items = Get-HXBackupList
    if ($items.Count -eq 0) {
        Write-Host "No backups yet. Run '.\hxtools.ps1 backup' to create one." -ForegroundColor Yellow
        return
    }
    $items | Format-Table Name, SizeMB, Modified -AutoSize
}

function Invoke-SetAddonUrl {
    param([string[]] $Rest)
    if (-not $Rest -or $Rest.Count -lt 2) {
        Write-Host "Usage: .\hxtools.ps1 set-addon-url <name> <github-url>" -ForegroundColor Yellow
        Write-Host "Example: .\hxtools.ps1 set-addon-url ffxifriendlist https://github.com/foo/FFXIFriendList" -ForegroundColor DarkGray
        return
    }
    $name = $Rest[0]
    $url = $Rest[1]
    $r = Set-HXAddonUrl -Name $name -Url $url
    Write-Host ""
    Write-Host "Saved custom URL for '$($r.Name)':" -ForegroundColor Green
    Write-Host "  $($r.Url)"
    if (-not $r.IsGitHub) {
        Write-Host "Warning: URL is not a recognized GitHub URL. check-updates will skip it." -ForegroundColor Yellow
    }
}

function Invoke-RemoveAddonUrl {
    param([string[]] $Rest)
    if (-not $Rest -or $Rest.Count -lt 1) {
        Write-Host "Usage: .\hxtools.ps1 remove-addon-url <name>" -ForegroundColor Yellow
        return
    }
    $name = $Rest[0]
    $ok = Remove-HXAddonUrl -Name $name
    if ($ok) {
        Write-Host "Removed custom URL for '$name'." -ForegroundColor Green
    }
    else {
        Write-Host "No custom URL found for '$name'." -ForegroundColor Yellow
    }
}

function Invoke-TestToast {
    $ok = Send-HXToast -Title "horizonxi-tools test" -Body "If you can see this, toast notifications work."
    if ($ok) {
        Write-Host "Toast fired. Check your notification center if you missed it." -ForegroundColor Green
    }
    else {
        Write-Host "Toast notifications are not available on this system." -ForegroundColor Yellow
    }
}

# Parse remaining args (very small, hand-rolled)
$opts = @{ Label = '' }
$positional = New-Object System.Collections.Generic.List[string]
if ($Args) {
    for ($i = 0; $i -lt $Args.Count; $i++) {
        $a = $Args[$i]
        switch ($a) {
            { $_ -ieq '-Label' -or $_ -ieq '--label' } {
                if (($i + 1) -lt $Args.Count) {
                    $opts.Label = $Args[$i + 1]
                    $i++
                }
                continue
            }
            default {
                $positional.Add($a)
            }
        }
    }
}

switch ($Command.ToLowerInvariant()) {
    'help'             { Show-Help }
    'show-config'      { Show-Config }
    'list-addons'      { Show-Addons }
    'list-backups'     { Show-Backups }
    'backup'           { $null = Invoke-HXBackup -Label $opts.Label }
    'check-updates'    {
        $result = Invoke-HXCheckUpdates
        $cfg = Get-HXConfig
        if ($cfg.updates.notify_on_update -and $result.UpdatesCount -gt 0) {
            Send-HXUpdateNotification -CheckResult $result
        }
    }
    'set-addon-url'    { Invoke-SetAddonUrl -Rest $positional.ToArray() }
    'remove-addon-url' { Invoke-RemoveAddonUrl -Rest $positional.ToArray() }
    'test-toast'       { Invoke-TestToast }
    default            { Show-Help }
}
