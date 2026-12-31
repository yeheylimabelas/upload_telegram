param(
    [string]$ParentFolder,
    [switch]$SkipSound
)

. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

$parentInput = Resolve-ValidFolderInput -InputPath $ParentFolder -PromptMessage "Masukkan path folder parent tertinggi atau folder album" -SkipSound:$SkipSound
if ($null -eq $parentInput) {
    exit 1
}

$logNames = @(
    "message_file.md",
    "message_media.md",
    "upload_log.md",
    "upload_log_2.md"
)

Write-Host "=== 1. Menghapus file log di seluruh subfolder ===" -ForegroundColor Cyan
$deletedLogs = 0
$failedLogs = 0

$logFiles = Get-ChildItem -LiteralPath $parentInput -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
    $logNames -contains $_.Name.ToLowerInvariant()
}

foreach ($logFile in $logFiles) {
    try {
        Remove-Item -LiteralPath $logFile.FullName -Force -ErrorAction Stop
        $deletedLogs++
        Write-Host " [HAPUS LOG] $($logFile.FullName)"
    } catch {
        $failedLogs++
        Write-Host " [GAGAL HAPUS LOG] $($logFile.FullName) -> $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "=== 2. Mengubah nama folder 'Convert' menjadi 'Heic to Jpg' ===" -ForegroundColor Cyan
$renamedConvert = 0
$failedConvert = 0

$convertDirs = Get-ChildItem -LiteralPath $parentInput -Recurse -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ieq "Convert" } |
    Sort-Object { $_.FullName.Length } -Descending

foreach ($convDir in $convertDirs) {
    $targetDir = Join-Path -Path $convDir.Parent.FullName -ChildPath "Heic to Jpg"
    try {
        if (Test-Path -LiteralPath $targetDir -PathType Container) {
            $children = Get-ChildItem -LiteralPath $convDir.FullName -Force -ErrorAction Stop
            foreach ($child in $children) {
                $uniqueDest = Get-UniqueDestinationPath -TargetDir $targetDir -FileName $child.Name
                Move-Item -LiteralPath $child.FullName -Destination $uniqueDest -ErrorAction Stop
            }
            $remainingChildren = @(Get-ChildItem -LiteralPath $convDir.FullName -Force -ErrorAction SilentlyContinue)
            if ($remainingChildren.Count -eq 0) {
                Remove-Item -LiteralPath $convDir.FullName -Force -ErrorAction Stop
            } else {
                throw "Folder Convert masih memiliki $($remainingChildren.Count) item tersisa."
            }
        } else {
            Rename-Item -LiteralPath $convDir.FullName -NewName "Heic to Jpg" -ErrorAction Stop
        }

        $stillExists = Test-Path -LiteralPath $convDir.FullName -PathType Container
        $targetExists = Test-Path -LiteralPath $targetDir -PathType Container
        if ($stillExists -or -not $targetExists) {
            throw "Verifikasi gagal: folder Convert masih ada atau Heic to Jpg belum terbentuk."
        }

        $renamedConvert++
        Write-Host " [RENAME OK] $($convDir.FullName) -> $targetDir" -ForegroundColor Green
    } catch {
        $failedConvert++
        if (-not $SkipSound) { Play-BreakSound }
        Write-Host " [GAGAL RENAME] $($convDir.FullName) -> $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "=== 3. Mengeluarkan isi folder 'Heic' naik 1 tingkat ke folder induknya ===" -ForegroundColor Cyan
$movedFromHeic = 0
$removedHeicDirs = 0
$failedHeic = 0

$heicDirs = Get-ChildItem -LiteralPath $parentInput -Recurse -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ieq "Heic" } |
    Sort-Object { $_.FullName.Length } -Descending

foreach ($hDir in $heicDirs) {
    $upOneLevel = $hDir.Parent.FullName
    $itemsInside = Get-ChildItem -LiteralPath $hDir.FullName -Force -ErrorAction SilentlyContinue
    $hadMoveError = $false

    foreach ($item in $itemsInside) {
        $destPath = Join-Path -Path $upOneLevel -ChildPath $item.Name
        $movedOk = $false
        $lastErr = ""
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                $uniqueDest = Get-UniqueDestinationPath -TargetDir $upOneLevel -FileName $item.Name
                Move-Item -LiteralPath $item.FullName -Destination $uniqueDest -ErrorAction Stop
                $movedFromHeic++
                $movedOk = $true
                Write-Host " [PINDAH] $($item.Name) -> $upOneLevel"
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
            $failedHeic++
            $hadMoveError = $true
            Write-Host " [GAGAL PINDAH] $($item.FullName) -> $lastErr" -ForegroundColor Yellow
        }
    }

    if (-not $hadMoveError) {
        try {
            Remove-Item -LiteralPath $hDir.FullName -Force -ErrorAction Stop
            $removedHeicDirs++
            Write-Host " [HAPUS FOLDER KOSONG] $($hDir.FullName)" -ForegroundColor Green
        } catch {
            Write-Host " [INFO] Folder Heic masih tersisa: $($hDir.FullName)" -ForegroundColor DarkYellow
        }
    }
}

Write-Host ""
Write-Host "=== 4. Mengembalikan isi 'Foto Besar' & 'File Dimensi' ke folder HP aslinya ===" -ForegroundColor Cyan
$movedBigPhotos = 0
$deletedResizedInStaging = 0
$removedBigPhotoDirs = 0
$failedBigPhotos = 0

$bigPhotoMap = @{
    "foto besar hp ervin"   = "HP Ervin"
    "foto besar hp novivi"  = "HP Novivi"
    "file dimensi hp ervin" = "HP Ervin"
    "file dimensi hp novivi"= "HP Novivi"
}

$bigPhotoDirs = Get-ChildItem -LiteralPath $parentInput -Recurse -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $bigPhotoMap.ContainsKey($_.Name.Trim().ToLowerInvariant()) } |
    Sort-Object { $_.FullName.Length } -Descending

foreach ($bpDir in $bigPhotoDirs) {
    $key = $bpDir.Name.Trim().ToLowerInvariant()
    $targetHpFolderName = $bigPhotoMap[$key]
    $targetHpDir = Join-Path -Path $bpDir.Parent.FullName -ChildPath $targetHpFolderName

    Ensure-Directory -DirPath $targetHpDir

    $itemsInside = Get-ChildItem -LiteralPath $bpDir.FullName -Recurse -File -Force -ErrorAction SilentlyContinue
    $hadMoveError = $false

    foreach ($fileItem in $itemsInside) {
        try {
            if (Test-IsLargeOrMediumFile -FileName $fileItem.Name) {
                Remove-Item -LiteralPath $fileItem.FullName -Force -ErrorAction Stop
                $deletedResizedInStaging++
                Write-Host " [HAPUS FILE RESIZE] $($fileItem.FullName)" -ForegroundColor DarkYellow
            } else {
                $destPath = Get-UniqueDestinationPath -TargetDir $targetHpDir -FileName $fileItem.Name
                Move-Item -LiteralPath $fileItem.FullName -Destination $destPath -ErrorAction Stop
                $movedBigPhotos++
                Write-Host " [KEMBALI] $($fileItem.Name) -> $targetHpFolderName\$(Split-Path -Leaf $destPath)" -ForegroundColor Green
            }
        } catch {
            $failedBigPhotos++
            $hadMoveError = $true
            Write-Host " [GAGAL PROSES] $($fileItem.FullName) -> $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    if (-not $hadMoveError) {
        try {
            $remainingItems = @(Get-ChildItem -LiteralPath $bpDir.FullName -Recurse -File -Force -ErrorAction SilentlyContinue)
            if ($remainingItems.Count -eq 0) {
                Remove-Item -LiteralPath $bpDir.FullName -Force -Recurse -ErrorAction Stop
                $removedBigPhotoDirs++
                Write-Host " [HAPUS FOLDER] $($bpDir.FullName)" -ForegroundColor Green
            } else {
                Write-Host " [INFO] Folder masih memiliki $($remainingItems.Count) file, tidak dihapus: $($bpDir.FullName)" -ForegroundColor DarkYellow
            }
        } catch {
            Write-Host " [INFO] Folder masih tersisa: $($bpDir.FullName)" -ForegroundColor DarkYellow
        }
    }
}

Write-Host ""
Write-Host "=== 5. Menghapus file berakhiran '(Large)' / '(Medium)' yang tersisa ===" -ForegroundColor Cyan
$deletedResizedRemaining = 0
$failedResizedRemaining = 0
$skipScanDirs = @("video besar", "heic", "heic to jpg", "convert")
$rootPrefix = $parentInput.TrimEnd('\', '/')

$rootWithSep = $parentInput.TrimEnd('\', '/') + '\'

$allFiles = Get-ChildItem -LiteralPath $parentInput -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
    $rel = if ($_.FullName.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        $_.FullName.Substring($rootWithSep.Length)
    } else {
        $_.Name
    }
    $segs = $rel.Split([char[]]@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries)
    $inSkippedDir = $false
    if ($segs.Count -gt 1) {
        for ($i = 0; $i -lt ($segs.Count - 1); $i++) {
            if ($skipScanDirs -contains $segs[$i].Trim().ToLowerInvariant()) {
                $inSkippedDir = $true
                break
            }
        }
    }
    (-not $inSkippedDir) -and (Test-IsLargeOrMediumFile -FileName $_.Name)
}

foreach ($f in $allFiles) {
    try {
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
        $deletedResizedRemaining++
        Write-Host " [HAPUS FILE RESIZE] $($f.FullName)" -ForegroundColor Green
    } catch {
        $failedResizedRemaining++
        Write-Host " [GAGAL HAPUS FILE RESIZE] $($f.FullName) -> $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

$totalDeletedResized = $deletedResizedInStaging + $deletedResizedRemaining
$totalFailedResized = $failedBigPhotos + $failedResizedRemaining

Write-Host ""
Write-Host "=== Ringkasan Cleanup Selesai ===" -ForegroundColor Cyan
Write-Host "File log dihapus               : $deletedLogs (Gagal: $failedLogs)"
Write-Host "Folder Convert di-rename       : $renamedConvert (Gagal: $failedConvert)"
Write-Host "Item keluar dari Heic          : $movedFromHeic (Gagal: $failedHeic)"
Write-Host "Folder Heic dibersihkan        : $removedHeicDirs"
Write-Host "Foto besar/dimensi dikembalikan: $movedBigPhotos (Gagal: $failedBigPhotos)"
Write-Host "Folder Foto/Dimensi dihapus    : $removedBigPhotoDirs"
Write-Host "File (Large)/(Medium) dihapus  : $totalDeletedResized (Gagal: $totalFailedResized)"

$totalErrors = $failedLogs + $failedConvert + $failedHeic + $totalFailedResized
if ($totalErrors -gt 0) {
    if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
    exit 1
}

if (-not $SkipSound) {
    Play-CompletedSound -WaitBeforeExit
}

exit 0