. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

Import-DotEnvToProcess -EnvFilePath $script:EnvFile
Write-AppLog -Message "Validasi .env dan MESSAGE_THREAD_ID berhasil." -Level "INFO"

if (-not (Test-RequiredCommands -Commands @("java", "javac", "ffmpeg"))) {
    Play-BreakSound -WaitBeforeExit
    exit 1
}

Set-Location -LiteralPath $script:WorkDir

$runStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$runStartTime = Get-Date

$parentInput = Resolve-ValidFolderInput -PromptMessage "Masukkan path folder album atau kumpulan album (sekali untuk semua tahap)"
if ($null -eq $parentInput) {
    exit 1
}

$minFreeBytes = 2GB
foreach ($checkPath in @($script:WorkDir, $parentInput)) {
    $qualifier = Split-Path -Path $checkPath -Qualifier -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($qualifier)) {
        continue
    }
    $driveLetter = $qualifier.TrimEnd(':')
    if ([string]::IsNullOrWhiteSpace($driveLetter)) {
        continue
    }
    $driveInfo = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
    if ($null -ne $driveInfo -and $driveInfo.Free -lt $minFreeBytes) {
        $freeGb = [Math]::Round($driveInfo.Free / 1GB, 2)
        Write-AppLog -Message "GAGAL: Sisa ruang di drive ${driveLetter}: tinggal $freeGb GB (< 2 GB batas aman). Proses dihentikan." -Level "WARNING"
        Play-BreakSound -WaitBeforeExit
        exit 1
    }
}

$stateRoot = Join-Path -Path $script:WorkDir -ChildPath ".state"
Ensure-Directory -DirPath $stateRoot

Get-ChildItem -LiteralPath $stateRoot -Filter "progress_*.state" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } |
    Remove-Item -Force -ErrorAction SilentlyContinue

$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    $hashBytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($parentInput.ToLowerInvariant()))
    $stateHash = ([System.BitConverter]::ToString($hashBytes)).Replace("-", "").Substring(0, 12)
} finally {
    $sha.Dispose()
}
$stateFile = Join-Path -Path $stateRoot -ChildPath "progress_$stateHash.state"
$completedStage = -1

if (Test-Path -LiteralPath $stateFile -PathType Leaf) {
    $rawState = (Get-Content -LiteralPath $stateFile -Raw -ErrorAction SilentlyContinue).Trim()
    $parsedStage = 0
    if ([int]::TryParse($rawState, [ref]$parsedStage)) {
        $completedStage = $parsedStage
        Write-AppLog -Message "State ditemukan. Tahap terakhir selesai: $completedStage. Lanjut otomatis." -Level "INFO"
    }
}

function Save-CompletedStage {
    param(
        [Parameter(Mandatory = $true)]
        [int]$StageNumber
    )

    $tempFile = "$stateFile.tmp.$PID"
    $payload = $StageNumber.ToString()

    for ($i = 1; $i -le 10; $i++) {
        try {
            [System.IO.File]::WriteAllText($tempFile, $payload, [System.Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath $tempFile -Destination $stateFile -Force -ErrorAction Stop
            return $true
        } catch {
            Start-Sleep -Milliseconds (150 * $i)
        }
    }

    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    Write-AppLog -Message "Gagal menyimpan state tahap $StageNumber ke $stateFile (file terkunci). Proses dihentikan." -Level "WARNING"
    return $false
}

$convertScript = Join-Path -Path $PSScriptRoot -ChildPath "2runConvertHeicToJpg.ps1"
$cleanupScript = Join-Path -Path $PSScriptRoot -ChildPath "3runAfterCompletedUploadAll.ps1"
$splitterScript = Join-Path -Path $PSScriptRoot -ChildPath "4runLargeFileSplitter.ps1"

if ($completedStage -lt 0) {
    Write-Host ""
    Write-Host "=== TAHAP 0: Sisir Video Besar (>= 50 MiB) ===" -ForegroundColor Cyan
    if (Test-Path -LiteralPath $splitterScript -PathType Leaf) {
        & $splitterScript -TargetFolder $parentInput -OnlyVideo -SkipSound
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Tahap 0 berhenti dengan exit code $LASTEXITCODE." -ForegroundColor Red
            Play-BreakSound -WaitBeforeExit
            exit $LASTEXITCODE
        }
    }
    if (-not (Save-CompletedStage -StageNumber 0)) { Play-BreakSound -WaitBeforeExit; exit 1 }
} else {
    Write-AppLog -Message "Skip TAHAP 0 (sudah selesai di state)." -Level "INFO"
}

if ($completedStage -lt 1) {
    Write-Host ""
    Write-Host "=== TAHAP 1: Compile Java (src -> build) ===" -ForegroundColor Cyan
    if (-not (Compile-TelegramUploaderJava)) {
        Write-Host "Compile gagal. Proses dihentikan." -ForegroundColor Red
        Play-BreakSound -WaitBeforeExit
        exit 1
    }
    if (-not (Save-CompletedStage -StageNumber 1)) { Play-BreakSound -WaitBeforeExit; exit 1 }
} else {
    Write-AppLog -Message "Skip TAHAP 1 (sudah selesai di state)." -Level "INFO"
}

if ($completedStage -lt 2) {
    Write-Host ""
    Write-Host "=== TAHAP 2: Kirim by File (Mode 1: HP Ervin -> HP Novivi) ===" -ForegroundColor Cyan
    $mode1Exit = Invoke-TelegramUploaderJava -FolderPath $parentInput -Mode "1"
    if ($mode1Exit -ne 0) {
        Write-Host "Mode 1 berhenti dengan exit code $mode1Exit. Tahap berikutnya dibatalkan." -ForegroundColor Red
        Play-BreakSound -WaitBeforeExit
        exit $mode1Exit
    }
    if (-not (Save-CompletedStage -StageNumber 2)) { Play-BreakSound -WaitBeforeExit; exit 1 }
} else {
    Write-AppLog -Message "Skip TAHAP 2 (sudah selesai di state)." -Level "INFO"
}

if ($completedStage -lt 3) {
    Write-Host ""
    Write-Host "=== TAHAP 3: Konversi HEIC ke JPG (2runConvertHeicToJpg.ps1) ===" -ForegroundColor Cyan
    & $convertScript -ParentFolder $parentInput -SkipSound
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Konversi HEIC berhenti dengan exit code $LASTEXITCODE. Tahap berikutnya dibatalkan." -ForegroundColor Red
        Play-BreakSound -WaitBeforeExit
        exit $LASTEXITCODE
    }
    if (-not (Save-CompletedStage -StageNumber 3)) { Play-BreakSound -WaitBeforeExit; exit 1 }
} else {
    Write-AppLog -Message "Skip TAHAP 3 (sudah selesai di state)." -Level "INFO"
}

if ($completedStage -lt 4) {
    Write-Host ""
    Write-Host "=== TAHAP 4: Kirim by Foto/Video (Mode 2 + Auto-Resize) ===" -ForegroundColor Cyan
    $mode2Exit = Invoke-TelegramUploaderJava -FolderPath $parentInput -Mode "2"
    if ($mode2Exit -ne 0) {
        Write-Host "Mode 2 berhenti dengan exit code $mode2Exit. Tahap cleanup dibatalkan." -ForegroundColor Red
        Play-BreakSound -WaitBeforeExit
        exit $mode2Exit
    }
    if (-not (Save-CompletedStage -StageNumber 4)) { Play-BreakSound -WaitBeforeExit; exit 1 }
} else {
    Write-AppLog -Message "Skip TAHAP 4 (sudah selesai di state)." -Level "INFO"
}

Write-Host ""
Write-Host "=== TAHAP 5: Rapikan & Bersihkan Log (3runAfterCompletedUploadAll.ps1) ===" -ForegroundColor Cyan
& $cleanupScript -ParentFolder $parentInput -SkipSound
if ($LASTEXITCODE -ne 0) {
    Write-Host "Tahap cleanup berhenti dengan exit code $LASTEXITCODE." -ForegroundColor Red
    Play-BreakSound -WaitBeforeExit
    exit $LASTEXITCODE
}

if (Test-Path -LiteralPath $stateFile -PathType Leaf) {
    Remove-Item -LiteralPath $stateFile -Force -ErrorAction SilentlyContinue
    Write-AppLog -Message "File state dihapus: $stateFile" -Level "INFO"
}

$legacyStateFile = Join-Path -Path $parentInput -ChildPath ".upload_progress.state"
if (Test-Path -LiteralPath $legacyStateFile -PathType Leaf) {
    Remove-Item -LiteralPath $legacyStateFile -Force -ErrorAction SilentlyContinue
    Write-AppLog -Message "File state lama dihapus: $legacyStateFile" -Level "INFO"
}

Clear-EnvMessageThreadId

$runStopwatch.Stop()
$elapsedFormatted = "{0:hh\:mm\:ss} ({1:N1} menit)" -f $runStopwatch.Elapsed, $runStopwatch.Elapsed.TotalMinutes

Write-AppLog -Message "=== Ringkasan Eksekusi 5runAutoAll ===" -Level "INFO"
Write-AppLog -Message "Folder target : $parentInput" -Level "INFO"
Write-AppLog -Message "Mulai         : $($runStartTime.ToString('yyyy-MM-dd HH:mm:ss'))" -Level "INFO"
Write-AppLog -Message "Total durasi  : $elapsedFormatted" -Level "INFO"
Write-AppLog -Message "Status akhir  : SUKSES (Tahap 0 sampai 5 selesai)" -Level "INFO"
if (-not [string]::IsNullOrWhiteSpace($script:SessionLogFile)) {
    Write-AppLog -Message "Log sesi      : $script:SessionLogFile" -Level "INFO"
}

Write-Host ""
Write-Host "=== SEMUA TAHAP SELESAI ===" -ForegroundColor Green
Play-CompletedSound -WaitBeforeExit
exit 0