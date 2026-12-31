param(
    [string]$TargetFolder,
    [switch]$OnlyVideo,
    [switch]$OnlyLargePhotos,
    [switch]$SkipSound
)

. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

function Test-IsAlbumFolder {
    param([string]$FolderPath)

    $albumMarkers = @($global:DeviceFolderNames + $global:StagingFolderNames | ForEach-Object { $_.ToLowerInvariant() })

    $subDirs = Get-ChildItem -LiteralPath $FolderPath -Directory -Force -ErrorAction SilentlyContinue
    foreach ($d in $subDirs) {
        if ($albumMarkers -contains $d.Name.Trim().ToLowerInvariant()) {
            return $true
        }
    }
    return $false
}

function Get-HpSourceLabel {
    param(
        [string]$FileFullPath,
        [string]$AlbumFullPath
    )

    $rootWithSep = $AlbumFullPath.TrimEnd('\', '/') + '\'
    if ($FileFullPath.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $FileFullPath.Substring($rootWithSep.Length)
        $segments = $rel.Split([char[]]@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries)
        foreach ($seg in $segments) {
            $lower = $seg.Trim().ToLowerInvariant()
            foreach ($devName in $global:DeviceFolderNames) {
                if ($lower -eq $devName.ToLowerInvariant()) { return $devName }
            }
        }
    }

    $albumLeafLower = (Split-Path -Path $AlbumFullPath -Leaf).Trim().ToLowerInvariant()
    foreach ($devName in $global:DeviceFolderNames) {
        if ($albumLeafLower -eq $devName.ToLowerInvariant()) { return $devName }
    }

    return $null
}

function Test-HasHiddenOrSystemAttribute {
    param(
        [System.IO.FileSystemInfo]$Item
    )

    if ($null -eq $Item) {
        return $false
    }

    $hiddenOrSystem = [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
    return (($Item.Attributes -band $hiddenOrSystem) -ne 0)
}

$photoExtensions = @(
    ".jpg", ".jpeg", ".png", ".heic", ".heif",
    ".webp", ".gif", ".bmp", ".tif", ".tiff"
)

$videoExtensions = @(
    ".mp4", ".mov", ".mkv", ".avi", ".webm",
    ".3gp", ".m4v", ".wmv", ".flv", ".ts"
)

$photoThresholdBytes = 10485760L # 10 MiB
$videoThresholdBytes = 50855936L # 48.5 MiB (aman dari overhead multipart 50 MiB)

$checkVideos = $true
$checkPhotos = $true
if ($OnlyVideo -and -not $OnlyLargePhotos) {
    $checkPhotos = $false
} elseif ($OnlyLargePhotos -and -not $OnlyVideo) {
    $checkVideos = $false
}

$rootInput = Resolve-ValidFolderInput -InputPath $TargetFolder -PromptMessage "Masukkan path folder album atau kumpulan album" -SkipSound:$SkipSound
if ($null -eq $rootInput) {
    exit 1
}

if (Test-IsAlbumFolder -FolderPath $rootInput) {
    $albumDirs = @([System.IO.DirectoryInfo]$rootInput)
} else {
    $subAlbumDirs = @(Get-ChildItem -LiteralPath $rootInput -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { -not (Test-HasHiddenOrSystemAttribute -Item $_) })
    if ($subAlbumDirs.Count -eq 0) {
        $albumDirs = @([System.IO.DirectoryInfo]$rootInput)
    } else {
        $albumDirs = $subAlbumDirs
    }
}

$movedPhotos = 0
$movedVideos = 0
$movedBytes = 0L
$skippedUnclassifiedPhoto = 0
$failedMoves = 0
$failedMoveItems = New-Object System.Collections.Generic.List[string]

foreach ($album in $albumDirs) {
    $albumPath = $album.FullName
    if ((Split-Path -Path $albumPath -Leaf).Trim().ToLowerInvariant() -eq "video besar") {
        continue
    }

    Write-Host ""
    Write-Host "=== Memproses album: $($album.Name) ===" -ForegroundColor Cyan

    $files = Get-FilesSkippingDirs -RootDir $albumPath -SkipDirNamesLower $global:IgnoredFolderNamesLower

    foreach ($file in $files) {
        if (Test-HasHiddenOrSystemAttribute -Item $file) {
            continue
        }

        $junkFiles = @("desktop.ini", "thumbs.db", ".ds_store")
        if ($junkFiles -contains $file.Name.ToLowerInvariant() -or $file.Extension -ieq ".tmp") {
            continue
        }

        $ext = $file.Extension.ToLowerInvariant()
        $size = [long]$file.Length

        if ($checkVideos -and ($videoExtensions -contains $ext)) {
            if ($size -ge $videoThresholdBytes) {
                $targetVideoDir = Join-Path -Path $albumPath -ChildPath "Video Besar"
                Ensure-Directory -DirPath $targetVideoDir
                $destPath = Get-UniqueDestinationPath -TargetDir $targetVideoDir -FileName $file.Name

                $moveRes = Invoke-MoveItemWithRetry -SourcePath $file.FullName -DestinationPath $destPath -SkipSound:$SkipSound
                if ($moveRes.Success) {
                    $movedVideos++
                    $movedBytes += $size
                    Write-AppLog -Message "[VIDEO BESAR] $($file.Name) -> Video Besar\$(Split-Path -Leaf $destPath)" -Level "INFO"
                } else {
                    $failedMoves++
                    $failedMoveItems.Add($file.FullName)
                    Write-AppLog -Message "[GAGAL PINDAH VIDEO] $($file.Name) -> $($moveRes.ErrorMessage)" -Level "WARNING"
                }
            }
        } elseif ($checkPhotos -and ($photoExtensions -contains $ext)) {
            if ($size -ge $photoThresholdBytes) {
                $hpLabel = Get-HpSourceLabel -FileFullPath $file.FullName -AlbumFullPath $albumPath
                if ($null -eq $hpLabel) {
                    $skippedUnclassifiedPhoto++
                    Write-Host "  [LEWAT FOTO NON-HP] $($file.Name)" -ForegroundColor DarkYellow
                    continue
                }

                $targetPhotoDir = Join-Path -Path $albumPath -ChildPath "Foto Besar $hpLabel"
                Ensure-Directory -DirPath $targetPhotoDir
                $destPath = Get-UniqueDestinationPath -TargetDir $targetPhotoDir -FileName $file.Name

                $moveRes = Invoke-MoveItemWithRetry -SourcePath $file.FullName -DestinationPath $destPath -SkipSound:$SkipSound
                if ($moveRes.Success) {
                    $movedPhotos++
                    $movedBytes += $size
                    Write-AppLog -Message "[FOTO BESAR $hpLabel] $($file.Name) -> Foto Besar $hpLabel\$(Split-Path -Leaf $destPath)" -Level "INFO"
                } else {
                    $failedMoves++
                    $failedMoveItems.Add($file.FullName)
                    Write-AppLog -Message "[GAGAL PINDAH FOTO] $($file.Name) -> $($moveRes.ErrorMessage)" -Level "WARNING"
                }
            }
        }
    }
}

$totalSizeLabel = if ($movedBytes -ge 1GB) {
    "{0:N2} GB" -f ($movedBytes / 1GB)
} else {
    "{0:N2} MB" -f ($movedBytes / 1MB)
}

Write-AppLog -Message "=== Ringkasan Splitter Selesai ===" -Level "INFO"
Write-AppLog -Message "Foto besar dipindahkan : $movedPhotos" -Level "INFO"
Write-AppLog -Message "Video besar dipindahkan: $movedVideos" -Level "INFO"
Write-AppLog -Message "Total ukuran dipindah  : $totalSizeLabel" -Level "INFO"
Write-AppLog -Message "Foto terlewat (non-HP) : $skippedUnclassifiedPhoto" -Level "INFO"
Write-AppLog -Message "Gagal pindah           : $failedMoves" -Level "INFO"

if ($failedMoveItems.Count -gt 0) {
    Write-AppLog -Message "Daftar file gagal dipindah:" -Level "WARNING"
    foreach ($itemPath in $failedMoveItems) {
        Write-AppLog -Message "  - $itemPath" -Level "WARNING"
    }
}

if ($failedMoves -gt 0) {
    if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
    exit 1
}

if (-not $SkipSound) {
    Play-CompletedSound -WaitBeforeExit
}

exit 0