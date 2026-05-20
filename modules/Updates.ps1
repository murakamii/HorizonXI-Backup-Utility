Set-StrictMode -Version Latest

function Get-HXCustomUrls {
    <#
    Returns a case-insensitive hashtable of addon-name -> URL from config.updates.custom_urls.
    #>
    param([Parameter(Mandatory)] $Config)
    $map = New-Object 'System.Collections.Hashtable' ([System.StringComparer]::OrdinalIgnoreCase)
    if ($Config.PSObject.Properties.Match('updates').Count -eq 0) { return $map }
    $u = $Config.updates
    if ($u.PSObject.Properties.Match('custom_urls').Count -eq 0) { return $map }
    $custom = $u.custom_urls
    if ($null -eq $custom) { return $map }
    foreach ($prop in $custom.PSObject.Properties) {
        if ($prop.Value) { $map[$prop.Name] = [string]$prop.Value }
    }
    return $map
}

function Invoke-HXCheckUpdates {
    param(
        [switch] $Quiet
    )

    $cfg = Get-HXConfig
    $registry = Get-HXAddonsRegistry
    $state = Get-HXState
    if (-not $state.ContainsKey('addons')) { $state['addons'] = @{} }

    $source = $cfg.updates.source
    $token = $cfg.updates.github_token
    $ignoreSet = Get-HXIgnoreSet -Config $cfg
    $customUrls = Get-HXCustomUrls -Config $cfg

    $names = @()
    switch ($source) {
        'default_txt' {
            $loaded = Get-LoadedAddonsFromDefaultTxt -InstallRoot $cfg.install_root -IncludePlugins:([bool]$cfg.updates.include_plugins)
            $names = $loaded.Addons
            if ($cfg.updates.include_plugins) {
                $names += $loaded.Plugins
            }
        }
        'all' {
            $names = @($registry.addons | ForEach-Object { $_.name })
        }
        'manual' {
            $names = @($cfg.updates.manual_addons)
        }
        default {
            throw "Unknown updates.source '$source' (use 'default_txt', 'all', or 'manual')"
        }
    }

    $names = @($names | Select-Object -Unique)
    $namesAfterIgnore = @($names | Where-Object { -not $ignoreSet.ContainsKey($_.ToLowerInvariant()) })
    $ignoredCount = $names.Count - $namesAfterIgnore.Count

    if (-not $Quiet) {
        Write-Host ""
        $extra = if ($ignoredCount -gt 0) { " ($ignoredCount ignored)" } else { '' }
        Write-Host "Checking updates for $($namesAfterIgnore.Count) addon(s) from source '$source'$extra..." -ForegroundColor Cyan
        Write-Host ""
    }

    $results = New-Object System.Collections.Generic.List[object]
    $unknownCount = 0
    $skippedCount = 0
    $newCount = 0
    $sameCount = 0
    $errorCount = 0

    foreach ($name in $namesAfterIgnore) {
        # 1. Try user-supplied custom URL first (overrides registry).
        # 2. Fall back to registry lookup.
        $resolvedUrl = $null
        $resolvedName = $name
        $sourceOfUrl = $null

        if ($customUrls.ContainsKey($name)) {
            $resolvedUrl = $customUrls[$name]
            $sourceOfUrl = 'custom'
        }
        else {
            $entry = Resolve-AddonRegistryEntry -AddonName $name -Registry $registry
            if ($entry) {
                $resolvedUrl = $entry.url
                $resolvedName = $entry.name
                $sourceOfUrl = 'registry'
            }
        }

        if (-not $resolvedUrl) {
            $results.Add([PSCustomObject]@{
                Addon = $name
                Status = 'unknown'
                Detail = "Not in registry. Add with: .\hxtools.ps1 set-addon-url $name <github-url>"
            })
            $unknownCount++
            continue
        }

        $ref = ConvertTo-GitHubRef -Url $resolvedUrl
        if (-not $ref) {
            $results.Add([PSCustomObject]@{
                Addon = $resolvedName
                Status = 'skipped'
                Detail = "Non-GitHub source: $resolvedUrl"
            })
            $skippedCount++
            continue
        }

        $commit = Get-LatestGitHubCommit -Ref $ref -Token $token
        if (-not $commit.Ok) {
            $results.Add([PSCustomObject]@{
                Addon = $resolvedName
                Status = 'error'
                Detail = "$($commit.Status): $($commit.Error)"
            })
            $errorCount++
            continue
        }

        $stateKey = $resolvedName
        $prevSha = $null
        if ($state.addons.ContainsKey($stateKey)) {
            $prevEntry = $state.addons[$stateKey]
            if ($prevEntry -is [hashtable] -and $prevEntry.ContainsKey('sha')) {
                $prevSha = $prevEntry['sha']
            }
        }

        $hasUpdate = ($null -ne $prevSha) -and ($prevSha -ne $commit.Sha)
        $isFirstSeen = ($null -eq $prevSha)

        $statusLabel = if ($hasUpdate) { 'new' } elseif ($isFirstSeen) { 'first-seen' } else { 'unchanged' }
        if ($hasUpdate) { $newCount++ } else { $sameCount++ }

        $results.Add([PSCustomObject]@{
            Addon         = $resolvedName
            Status        = $statusLabel
            Sha           = $commit.ShortSha
            PrevSha       = if ($prevSha) { $prevSha.Substring(0, [Math]::Min(7, $prevSha.Length)) } else { '-' }
            Date          = $commit.Date
            Message       = $commit.Message
            CommitUrl     = $commit.Url
            RegistryUrl   = $resolvedUrl
            UrlSource     = $sourceOfUrl
        })

        $state.addons[$stateKey] = @{
            sha        = $commit.Sha
            checked_at = (Get-Date).ToString('o')
            url        = $resolvedUrl
        }
    }

    Save-HXState -State $state

    if (-not $Quiet) {
        Format-HXUpdateReport -Results $results
        Write-Host ""
        Write-Host "Summary:" -ForegroundColor Cyan
        Write-Host ("  Updates available : {0}" -f $newCount) -ForegroundColor $(if ($newCount -gt 0) { 'Green' } else { 'Gray' })
        Write-Host ("  Up to date        : {0}" -f $sameCount)
        Write-Host ("  Unknown / missing : {0}" -f $unknownCount)
        Write-Host ("  Skipped (non-GH)  : {0}" -f $skippedCount)
        Write-Host ("  Errors            : {0}" -f $errorCount)
        if ($ignoredCount -gt 0) {
            Write-Host ("  Ignored           : {0}" -f $ignoredCount)
        }
    }

    return [PSCustomObject]@{
        Results       = $results.ToArray()
        UpdatesCount  = $newCount
        UnknownCount  = $unknownCount
        ErrorCount    = $errorCount
        FirstSeenCount = ($results | Where-Object { $_.Status -eq 'first-seen' } | Measure-Object).Count
    }
}

function Format-HXUpdateReport {
    param([Parameter(Mandatory)] $Results)

    $updates   = @($Results | Where-Object { $_.Status -eq 'new' })
    $firstSeen = @($Results | Where-Object { $_.Status -eq 'first-seen' })
    $errors    = @($Results | Where-Object { $_.Status -eq 'error' })
    $unknown   = @($Results | Where-Object { $_.Status -eq 'unknown' })
    $skipped   = @($Results | Where-Object { $_.Status -eq 'skipped' })

    if ($updates.Count -gt 0) {
        Write-Host ""
        Write-Host "=== Updates available ===" -ForegroundColor Green
        foreach ($r in $updates) {
            Write-Host ("  {0,-30} {1} -> {2}  {3}" -f $r.Addon, $r.PrevSha, $r.Sha, $r.Date) -ForegroundColor Green
            Write-Host ("    {0}" -f $r.Message) -ForegroundColor Gray
            Write-Host ("    {0}" -f $r.CommitUrl) -ForegroundColor DarkGray
        }
    }

    if ($firstSeen.Count -gt 0) {
        Write-Host ""
        Write-Host "=== First-seen (baseline recorded) ===" -ForegroundColor Yellow
        foreach ($r in $firstSeen) {
            Write-Host ("  {0,-30} {1}  {2}" -f $r.Addon, $r.Sha, $r.Date) -ForegroundColor Yellow
        }
    }

    if ($errors.Count -gt 0) {
        Write-Host ""
        Write-Host "=== Errors ===" -ForegroundColor Red
        foreach ($r in $errors) {
            Write-Host ("  {0,-30} {1}" -f $r.Addon, $r.Detail) -ForegroundColor Red
        }
    }

    if ($unknown.Count -gt 0) {
        Write-Host ""
        Write-Host "=== Unknown (no URL in registry or custom_urls) ===" -ForegroundColor DarkYellow
        foreach ($r in $unknown) {
            Write-Host ("  {0}" -f $r.Addon) -ForegroundColor DarkYellow
            Write-Host ("    {0}" -f $r.Detail) -ForegroundColor DarkGray
        }
    }

    if ($skipped.Count -gt 0) {
        Write-Host ""
        Write-Host "=== Skipped (non-GitHub source) ===" -ForegroundColor DarkGray
        foreach ($r in $skipped) {
            Write-Host ("  {0,-30} {1}" -f $r.Addon, $r.Detail) -ForegroundColor DarkGray
        }
    }
}

function Set-HXAddonUrl {
    <#
    Persist a GitHub URL for an addon into config.json under updates.custom_urls.
    #>
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Url
    )

    $configPath = Join-Path (Get-HXToolsRoot) 'config.json'
    $raw = Get-Content -Raw -Path $configPath
    $cfg = $raw | ConvertFrom-Json

    if ($cfg.updates.PSObject.Properties.Match('custom_urls').Count -eq 0) {
        $cfg.updates | Add-Member -NotePropertyName 'custom_urls' -NotePropertyValue ([PSCustomObject]@{}) -Force
    }
    if ($null -eq $cfg.updates.custom_urls) {
        $cfg.updates.custom_urls = [PSCustomObject]@{}
    }

    # Validate URL is a GitHub one (warn but accept other URLs too)
    $ref = ConvertTo-GitHubRef -Url $Url
    $isGitHub = ($null -ne $ref)

    $cfg.updates.custom_urls | Add-Member -NotePropertyName $Name -NotePropertyValue $Url -Force

    $cfg | ConvertTo-Json -Depth 10 | Out-File -FilePath $configPath -Encoding utf8 -NoNewline

    return [PSCustomObject]@{
        Name = $Name
        Url = $Url
        IsGitHub = $isGitHub
        ConfigPath = $configPath
    }
}

function Remove-HXAddonUrl {
    param([Parameter(Mandatory)] [string] $Name)

    $configPath = Join-Path (Get-HXToolsRoot) 'config.json'
    $raw = Get-Content -Raw -Path $configPath
    $cfg = $raw | ConvertFrom-Json

    if ($cfg.updates.PSObject.Properties.Match('custom_urls').Count -eq 0 -or $null -eq $cfg.updates.custom_urls) {
        return $false
    }

    # Build a new custom_urls object without the named entry (case-insensitive)
    $newCustom = [PSCustomObject]@{}
    $found = $false
    foreach ($prop in $cfg.updates.custom_urls.PSObject.Properties) {
        if ($prop.Name -ieq $Name) { $found = $true; continue }
        $newCustom | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value -Force
    }
    if (-not $found) { return $false }

    $cfg.updates.custom_urls = $newCustom
    $cfg | ConvertTo-Json -Depth 10 | Out-File -FilePath $configPath -Encoding utf8 -NoNewline
    return $true
}
