param(
    [string]$TargetFolder,
    [switch]$OnlyVideo,
    [switch]$OnlyLargePhotos,
    [switch]$SkipSound
)

. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

function Test-IsAlbumFolder {
    param([string]$FolderPath)

    $albumMarkers = @(
        "hp ervin",
        "hp novivi",
        "video besar",
        "foto besar hp ervin",
        "foto besar hp novivi",
        "file dimensi hp ervin",
        "file dimensi hp novivi"
    )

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
            if ($lower -eq "hp ervin") { return "HP Ervin" }
            if ($lower -eq "hp novivi") { return "HP Novivi" }
        }
    }

    $albumLeafLower = (Split-Path -Path $AlbumFullPath -Leaf).Trim().ToLowerInvariant()
    if ($albumLeafLower -eq "hp ervin") { return "HP Ervin" }
    if ($albumLeafLower -eq "hp novivi") { return "HP Novivi" }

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

function Test-IsIgnoredFolder {
    param(
        [string]$FileFullPath,
        [string]$AlbumFullPath
    )

    $ignoredNames = @(
        "video besar",
        "foto besar hp ervin",
        "foto besar hp novivi",
        "file dimensi hp ervin",
        "file dimensi hp novivi",
        "convert",
        "heic",
        "heic to jpg",
        '$recycle.bin',
        "system volume information"
    )

    $rootWithSep = $AlbumFullPath.TrimEnd('\', '/') + '\'
    if (-not $FileFullPath.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }

    $rel = $FileFullPath.Substring($rootWithSep.Length)
    $segments = $rel.Split([char[]]@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries)

    if ($segments.Count -le 1) {
        return $false
    }

    for ($i = 0; $i -lt ($segments.Count - 1); $i++) {
        $folderSeg = $segments[$i].Trim().ToLowerInvariant()
        if ($ignoredNames -contains $folderSeg) {
            return $true
        }

        $checkDirPath = Join-Path -Path $AlbumFullPath -ChildPath (($segments[0..$i]) -join '\')
        if (Test-Path -LiteralPath $checkDirPath -PathType Container) {
            $dirObj = Get-Item -LiteralPath $checkDirPath -Force -ErrorAction SilentlyContinue
            if (Test-HasHiddenOrSystemAttribute -Item $dirObj) {
                return $true
            }
        }
    }

    return $false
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

    $files = Get-ChildItem -LiteralPath $albumPath -Recurse -File -Force -ErrorAction SilentlyContinue

    foreach ($file in $files) {
        if (Test-HasHiddenOrSystemAttribute -Item $file) {
            continue
        }

        $junkFiles = @("desktop.ini", "thumbs.db", ".ds_store")
        if ($junkFiles -contains $file.Name.ToLowerInvariant() -or $file.Extension -ieq ".tmp") {
            continue
        }

        if (Test-IsIgnoredFolder -FileFullPath $file.FullName -AlbumFullPath $albumPath) {
            continue
        }

        $ext = $file.Extension.ToLowerInvariant()
        $size = [long]$file.Length

        if ($checkVideos -and ($videoExtensions -contains $ext)) {
            if ($size -ge $videoThresholdBytes) {
                $targetVideoDir = Join-Path -Path $albumPath -ChildPath "Video Besar"
                Ensure-Directory -DirPath $targetVideoDir
                $destPath = Get-UniqueDestinationPath -TargetDir $targetVideoDir -FileName $file.Name

            $movedOk = $false
                $lastErr = ""
                for ($attempt = 1; $attempt -le 3; $attempt++) {
                    try {
                        Move-Item -LiteralPath $file.FullName -Destination $destPath -ErrorAction Stop
                        $movedVideos++
                        $movedOk = $true
                        Write-Host "  [VIDEO BESAR] $($file.Name) -> Video Besar\$(Split-Path -Leaf $destPath)" -ForegroundColor Green
                        break
                    } catch {
                        $lastErr = $_.Exception.Message
                        if (-not $SkipSound) { Play-BreakSound }
                        if (Test-IsPermanentFileError -ErrorRecord $_) {
                            break
                        }
                        Start-Sleep -Milliseconds (1000 * $attempt)
                    }
                }
                if (-not $movedOk) {
                    $failedMoves++
                    $failedMoveItems.Add($file.FullName)
                    Write-Host "  [GAGAL PINDAH VIDEO] $($file.Name) -> $lastErr" -ForegroundColor Yellow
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

                try {
                    Move-Item -LiteralPath $file.FullName -Destination $destPath -ErrorAction Stop
                    $movedPhotos++
                    Write-Host "  [FOTO BESAR $hpLabel] $($file.Name) -> Foto Besar $hpLabel\$(Split-Path -Leaf $destPath)" -ForegroundColor Green
                } catch {
                    $failedMoves++
                    $failedMoveItems.Add($file.FullName)
                    Write-Host "  [GAGAL PINDAH FOTO] $($file.Name) -> $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
        }
    }
}

Write-Host ""
Write-Host "=== Ringkasan Selesai ===" -ForegroundColor Cyan
Write-Host "Foto besar dipindahkan : $movedPhotos"
Write-Host "Video besar dipindahkan: $movedVideos"
Write-Host "Foto terlewat (non-HP) : $skippedUnclassifiedPhoto"
Write-Host "Gagal pindah           : $failedMoves"

if ($failedMoveItems.Count -gt 0) {
    Write-Host ""
    Write-Host "Daftar file gagal dipindah:" -ForegroundColor Yellow
    foreach ($itemPath in $failedMoveItems) {
        Write-Host "  - $itemPath" -ForegroundColor Yellow
    }
}

if ($failedMoves -gt 0) {
    if (-not $SkipSound) { Play-BreakSound }
    exit 1
}

if (-not $SkipSound) {
    Play-CompletedSound -WaitBeforeExit
}

exit 0