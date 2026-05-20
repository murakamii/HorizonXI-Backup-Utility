Set-StrictMode -Version Latest

function Get-HXIgnoreSet {
    param([Parameter(Mandatory)] $Config)
    $set = @{}
    if ($Config.PSObject.Properties.Match('ignore_addons').Count -gt 0) {
        foreach ($n in @($Config.ignore_addons)) {
            if ($n) { $set[$n.ToLowerInvariant()] = $true }
        }
    }
    return $set
}

function Resolve-LoadedAddonFolders {
    <#
    Match each loaded addon name (case-insensitive) to its actual folder on disk
    and return the case-preserved folder names. Filters out ignored addons.
    #>
    param(
        [Parameter(Mandatory)] [string] $InstallRoot,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [string[]] $LoadedAddonNames,
        [hashtable] $IgnoreSet = @{}
    )

    $addonsDir = Join-Path $InstallRoot 'addons'
    if (-not (Test-Path $addonsDir)) { return @() }

    $diskFolders = @{}
    foreach ($f in Get-ChildItem -Path $addonsDir -Directory) {
        $diskFolders[$f.Name.ToLowerInvariant()] = $f.Name
    }

    $result = New-Object System.Collections.Generic.List[string]
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($name in $LoadedAddonNames) {
        $key = $name.ToLowerInvariant()
        if ($IgnoreSet.ContainsKey($key)) { continue }
        if ($diskFolders.ContainsKey($key)) {
            $result.Add($diskFolders[$key])
        }
        else {
            $missing.Add($name)
        }
    }
    return [PSCustomObject]@{
        Folders = $result.ToArray()
        Missing = $missing.ToArray()
    }
}

function Invoke-HXBackup {
    param(
        [string] $Label,
        [switch] $Quiet
    )

    $cfg = Get-HXConfig
    $installRoot = $cfg.install_root
    if (-not (Test-Path $installRoot)) {
        throw "install_root '$installRoot' does not exist. Check config.json."
    }

    $dest = $cfg.backup.destination
    if (-not (Test-Path $dest)) {
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
    }

    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $suffix = if ($Label) { "_$Label" } else { '' }
    $archiveName = "hxbackup_${timestamp}${suffix}.zip"
    $archivePath = Join-Path $dest $archiveName

    $stagingRoot = Join-Path $env:TEMP "hxtools_stage_$timestamp"
    if (Test-Path $stagingRoot) { Remove-Item -Recurse -Force $stagingRoot }
    New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null

    # Build the full list of relative paths to back up
    $pathsToBackup = New-Object System.Collections.Generic.List[string]
    foreach ($p in @($cfg.backup.paths)) { $pathsToBackup.Add($p) }

    $ignoreSet = Get-HXIgnoreSet -Config $cfg
    $missingAddons = @()
    if ($cfg.backup.include_loaded_addons) {
        $loaded = Get-LoadedAddonsFromDefaultTxt -InstallRoot $installRoot
        $resolved = Resolve-LoadedAddonFolders `
            -InstallRoot $installRoot `
            -LoadedAddonNames $loaded.Addons `
            -IgnoreSet $ignoreSet
        foreach ($folder in $resolved.Folders) {
            $pathsToBackup.Add((Join-Path 'addons' $folder))
        }
        $missingAddons = $resolved.Missing
    }

    if (-not $Quiet) {
        Write-Host ""
        Write-Host "Backing up from: $installRoot" -ForegroundColor Cyan
        Write-Host "Archive: $archivePath" -ForegroundColor Cyan
        Write-Host ""
    }

    try {
        $totalFiles = 0
        $totalBytes = [int64]0

        foreach ($relPath in $pathsToBackup) {
            $src = Join-Path $installRoot $relPath
            if (-not (Test-Path $src)) {
                if (-not $Quiet) { Write-Host "  (skipped, missing) $relPath" -ForegroundColor DarkYellow }
                continue
            }

            $stagedTarget = Join-Path $stagingRoot $relPath
            $stagedParent = Split-Path -Parent $stagedTarget
            if ($stagedParent -and -not (Test-Path $stagedParent)) {
                New-Item -ItemType Directory -Path $stagedParent -Force | Out-Null
            }

            # Build robocopy exclusion args from exclude_globs (file-only excludes)
            $excludeFiles = @()
            foreach ($glob in @($cfg.backup.exclude_globs)) {
                if ($glob -and -not $glob.Contains('\')) { $excludeFiles += $glob }
            }

            $count = 0
            $bytes = [int64]0

            if (Test-Path $src -PathType Container) {
                $rcArgs = @($src, $stagedTarget, '/E', '/COPY:DAT', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/NS', '/NC')
                if ($excludeFiles.Count -gt 0) { $rcArgs += @('/XF') + $excludeFiles }
                $null = & robocopy @rcArgs
                if ($LASTEXITCODE -ge 8) {
                    throw "robocopy failed for '$src' with exit code $LASTEXITCODE"
                }
                $stagedItems = @(Get-ChildItem -Path $stagedTarget -Recurse -File -ErrorAction SilentlyContinue)
                $count = $stagedItems.Count
                if ($count -gt 0) {
                    $bytes = ($stagedItems | Measure-Object -Property Length -Sum).Sum
                    if (-not $bytes) { $bytes = 0 }
                }
            }
            else {
                Copy-Item -Path $src -Destination $stagedTarget -Force
                $count = 1
                $bytes = (Get-Item $stagedTarget).Length
            }

            $totalFiles += $count
            $totalBytes += $bytes

            if (-not $Quiet) {
                $label = if ($relPath.Length -le 32) { $relPath } else { '...' + $relPath.Substring($relPath.Length - 29) }
                Write-Host ("  staged {0,-32} {1,6} files  {2,9:N0} KB" -f $label, $count, [int]($bytes / 1KB))
            }
        }

        # Manifest at staging root, captured before compression
        $manifest = [PSCustomObject]@{
            timestamp        = (Get-Date).ToString('o')
            install_root     = $installRoot
            paths            = $pathsToBackup.ToArray()
            file_count       = $totalFiles
            byte_count       = $totalBytes
            missing_addons   = $missingAddons
            tool_version     = '0.2.0'
        }
        $manifest | ConvertTo-Json -Depth 5 | Out-File -FilePath (Join-Path $stagingRoot 'MANIFEST.json') -Encoding utf8

        if (-not $Quiet) {
            Write-Host ""
            Write-Host "Compressing $totalFiles files ($([int]($totalBytes / 1MB)) MB)..." -ForegroundColor Cyan
        }

        $itemsToZip = @(Get-ChildItem -Path $stagingRoot)
        Compress-Archive -Path $itemsToZip.FullName -DestinationPath $archivePath -CompressionLevel Optimal -Force

        $archiveBytes = (Get-Item $archivePath).Length

        $kept, $removed = Invoke-HXBackupRotation -Destination $dest -Retention $cfg.backup.retention

        if (-not $Quiet) {
            Write-Host ""
            Write-Host ("Backup complete: {0} ({1:N1} MB)" -f $archiveName, ($archiveBytes / 1MB)) -ForegroundColor Green
            Write-Host ("Retained snapshots: {0}" -f $kept.Count) -ForegroundColor Gray
            if ($removed.Count -gt 0) {
                Write-Host ("Removed (rotated): {0}" -f $removed.Count) -ForegroundColor Gray
            }
            if ($missingAddons.Count -gt 0) {
                Write-Host ""
                Write-Host "Loaded but no folder found (not backed up):" -ForegroundColor DarkYellow
                foreach ($m in $missingAddons) { Write-Host "  $m" -ForegroundColor DarkYellow }
            }
        }

        return [PSCustomObject]@{
            Archive       = $archivePath
            FileCount     = $totalFiles
            ByteCount     = $totalBytes
            ArchiveBytes  = $archiveBytes
            Retained      = $kept.Count
            Removed       = $removed.Count
            MissingAddons = $missingAddons
        }
    }
    finally {
        if (Test-Path $stagingRoot) {
            Remove-Item -Recurse -Force $stagingRoot -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-HXBackupRotation {
    param(
        [Parameter(Mandatory)] [string] $Destination,
        [Parameter(Mandatory)] [int] $Retention
    )

    if ($Retention -le 0) {
        $all = @(Get-ChildItem -Path $Destination -Filter 'hxbackup_*.zip' -File)
        return @($all, @())
    }

    $archives = @(Get-ChildItem -Path $Destination -Filter 'hxbackup_*.zip' -File |
        Sort-Object LastWriteTime -Descending)

    $keep   = @($archives | Select-Object -First $Retention)
    $remove = @($archives | Select-Object -Skip $Retention)

    foreach ($old in $remove) {
        Remove-Item -Force -Path $old.FullName
    }

    return @($keep, $remove)
}

function Get-HXBackupList {
    $cfg = Get-HXConfig
    $dest = $cfg.backup.destination
    if (-not (Test-Path $dest)) { return @() }

    return Get-ChildItem -Path $dest -Filter 'hxbackup_*.zip' -File |
        Sort-Object LastWriteTime -Descending |
        ForEach-Object {
            [PSCustomObject]@{
                Name      = $_.Name
                SizeMB    = [Math]::Round($_.Length / 1MB, 2)
                Modified  = $_.LastWriteTime
                Path      = $_.FullName
            }
        }
}
