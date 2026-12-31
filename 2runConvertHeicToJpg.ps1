param(
    [string]$ParentFolder,
    [switch]$SkipSound
)

. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

$folderInput = Resolve-ValidFolderInput -InputPath $ParentFolder -PromptMessage "Masukkan path folder berisi file HEIC atau folder parent" -SkipSound:$SkipSound
if ($null -eq $folderInput) {
    exit 1
}

$hasFfmpeg = $null -ne (Get-Command ffmpeg -ErrorAction SilentlyContinue)
if (-not $hasFfmpeg) {
    Write-Host "ERROR: 'ffmpeg' tidak ditemukan di PATH. Konversi dibatalkan." -ForegroundColor Red
    if (-not $SkipSound) { Play-BreakSound }
    exit 1
}

$allHeicFiles = Get-ChildItem -LiteralPath $folderInput -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object {
        $_.Extension -ieq ".heic" -and
        -not ($_.FullName -match '\\(Convert|Heic|Heic to Jpg|Video Besar|Foto Besar HP Ervin|Foto Besar HP Novivi|File Dimensi HP Ervin|File Dimensi HP Novivi)\\')
    }

$files = @($allHeicFiles)
if ($files.Count -eq 0) {
    Write-Host "Tidak ada file .heic ditemukan di: $folderInput"
    if (-not $SkipSound) { Play-CompletedSound }
    exit 0
}

$hasExifTool = $null -ne (Get-Command exiftool -ErrorAction SilentlyContinue)
if (-not $hasExifTool) {
    Write-Host "Catatan: 'exiftool' tidak terdeteksi. Timestamp file (CreationTime & LastWriteTime) tetap disalin dari HEIC." -ForegroundColor Yellow
}

$total = $files.Count
$idx = 0
$ok = 0
$fail = 0
$moveFail = 0
$failedConvertFiles = New-Object System.Collections.Generic.List[string]
$failedMoveFiles = New-Object System.Collections.Generic.List[string]

foreach ($file in $files) {
    $idx++
    $currentDir = $file.DirectoryName
    $outDir = Join-Path -Path $currentDir -ChildPath "Convert"
    $heicArchiveDir = Join-Path -Path $currentDir -ChildPath "Heic"

    Ensure-Directory -DirPath $outDir
    Ensure-Directory -DirPath $heicArchiveDir

    $origCreationTime = $file.CreationTime
    $origLastWriteTime = $file.LastWriteTime

    $outFile = Get-UniqueDestinationPath -TargetDir $outDir -FileName ($file.BaseName + ".jpg")
    $movedFile = Get-UniqueDestinationPath -TargetDir $heicArchiveDir -FileName $file.Name

    Write-Host "[$idx/$total] Konversi: $($file.FullName) -> Convert\$(Split-Path -Leaf $outFile)"

    & ffmpeg -hide_banner -loglevel error -y -i $file.FullName -map_metadata 0 -q:v 1 $outFile
    $jpgValid = $false
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $outFile -PathType Leaf)) {
        $jpgInfo = Get-Item -LiteralPath $outFile -ErrorAction SilentlyContinue
        if ($null -ne $jpgInfo -and [long]$jpgInfo.Length -gt 0L) {
            $jpgValid = $true
        } else {
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        }
    }

    if ($jpgValid) {
        if ($hasExifTool) {
            & exiftool -overwrite_original -TagsFromFile $file.FullName -All:All $outFile 2>$null | Out-Null
        }

        try {
            $jpgItem = Get-Item -LiteralPath $outFile -ErrorAction Stop
            $jpgItem.CreationTime = $origCreationTime
            $jpgItem.LastWriteTime = $origLastWriteTime
        } catch {
            Write-Host "  [PERINGATAN] Gagal menyalin timestamp file ke JPG: $($_.Exception.Message)" -ForegroundColor Yellow
        }

        $movedOk = $false
        $lastMoveErr = ""
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Move-Item -LiteralPath $file.FullName -Destination $movedFile -ErrorAction Stop
                $ok++
                $movedOk = $true
                Play-SucceeddSound
                Write-Host "  [OK] Dipindah ke Heic\$(Split-Path -Leaf $movedFile)" -ForegroundColor Green
                break
            } catch {
                $lastMoveErr = $_.Exception.Message
                if (-not $SkipSound) { Play-BreakSound }
                if (Test-IsPermanentFileError -ErrorRecord $_) {
                    break
                }
                Start-Sleep -Milliseconds (1000 * $attempt)
            }
        }
        if (-not $movedOk) {
            $moveFail++
            $failedMoveFiles.Add($file.FullName)
            Write-Host "  [KONVERSI OK, GAGAL PINDAH] $($file.Name) -> $lastMoveErr" -ForegroundColor Yellow
        }
    } else {
        $fail++
        $failedConvertFiles.Add($file.FullName)
        Write-Host "  [GAGAL KONVERSI / FILE KOSONG] $($file.Name)" -ForegroundColor Red
    }
}

Write-Host ""
Write-Host "Selesai konversi. Berhasil: $ok | Gagal konversi: $fail | Gagal pindah: $moveFail"

if ($failedConvertFiles.Count -gt 0) {
    Write-Host "Daftar file gagal konversi:" -ForegroundColor Red
    foreach ($f in $failedConvertFiles) {
        Write-Host "  - $f" -ForegroundColor Red
    }
}

if ($failedMoveFiles.Count -gt 0) {
    Write-Host "Daftar file gagal pindah ke Heic:" -ForegroundColor Yellow
    foreach ($f in $failedMoveFiles) {
        Write-Host "  - $f" -ForegroundColor Yellow
    }
}

if ($fail -gt 0 -or $moveFail -gt 0) {
    if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
    exit 1
}

if (-not $SkipSound) {
    Play-CompletedSound -WaitBeforeExit
}

exit 0