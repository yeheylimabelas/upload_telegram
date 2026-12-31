param(
    [string]$ParentFolder,
    [switch]$SkipSound,
    [int]$MaxParallel = 0
)

. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

$folderInput = Resolve-ValidFolderInput -InputPath $ParentFolder -PromptMessage "Masukkan path folder berisi file HEIC atau folder parent" -SkipSound:$SkipSound
if ($null -eq $folderInput) {
    exit 1
}

$hasFfmpeg = $null -ne (Get-Command ffmpeg -ErrorAction SilentlyContinue)
if (-not $hasFfmpeg) {
    Write-AppLog -Message "ERROR: 'ffmpeg' tidak ditemukan di PATH. Konversi dibatalkan." -Level "WARNING"
    if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
    exit 1
}

$files = @(Get-FilesSkippingDirs -RootDir $folderInput -SkipDirNamesLower $global:IgnoredFolderNamesLower |
    Where-Object { $_.Extension -ieq ".heic" })

if ($files.Count -eq 0) {
    Write-AppLog -Message "Tidak ada file .heic ditemukan di: $folderInput" -Level "INFO"
    if (-not $SkipSound) { Play-CompletedSound -WaitBeforeExit }
    exit 0
}

if ($MaxParallel -lt 1) { $MaxParallel = $global:DefaultHeicMaxParallel }
$total = $files.Count
$ok = 0
$fail = 0
$moveFail = 0
$failedConvertFiles = New-Object System.Collections.Generic.List[string]
$failedMoveFiles = New-Object System.Collections.Generic.List[string]
$reservedPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$rootWithSep = $folderInput.TrimEnd('\', '/') + '\'

Write-AppLog -Message "Memulai konversi $total file HEIC (paralel maks $MaxParallel)..." -Level "INFO"

$activeTasks = New-Object System.Collections.Generic.List[object]

function Format-SafeProcessArg {
    param([Parameter(Mandatory = $true)][string]$Value)
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Complete-HeicConversionTask {
    param([Parameter(Mandatory = $true)]$Task)

    $proc = $Task.Process
    $stderrText = ""
    $exitCode = -1
    try {
        $stderrText = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        $exitCode = $proc.ExitCode
    } finally {
        $proc.Dispose()
    }

    $elapsedSec = [Math]::Round(([datetime]::UtcNow - $Task.StartedUtc).TotalSeconds, 1)
    $file = $Task.File
    $outFile = $Task.OutFile
    $movedFile = $Task.MovedFile
    $relLabel = if ($file.FullName.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        $file.FullName.Substring($rootWithSep.Length)
    } else {
        $file.Name
    }

    $jpgValid = $false
    if ($exitCode -eq 0 -and (Test-Path -LiteralPath $outFile -PathType Leaf)) {
        $jpgInfo = Get-Item -LiteralPath $outFile -ErrorAction SilentlyContinue
        if ($null -ne $jpgInfo -and [long]$jpgInfo.Length -gt 0L) {
            $jpgValid = $true
        } else {
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        }
    }

    if ($jpgValid) {
        try {
            $jpgItem = Get-Item -LiteralPath $outFile -ErrorAction Stop
            $jpgItem.CreationTime = $Task.OrigCreationTime
            $jpgItem.LastWriteTime = $Task.OrigLastWriteTime
        } catch {
            Write-AppLog -Message "[PERINGATAN] Gagal menyalin timestamp file ke JPG ($relLabel): $($_.Exception.Message)" -Level "WARNING"
        }

        $moveRes = Invoke-MoveItemWithRetry -SourcePath $file.FullName -DestinationPath $movedFile -SkipSound:$SkipSound
        if ($moveRes.Success) {
            $script:ok++
            if (-not $SkipSound) { Play-SuccessSound }
            Write-AppLog -Message "[$($Task.Index)/$total] OK ($($elapsedSec)s): $relLabel -> Convert\$(Split-Path -Leaf $outFile)" -Level "INFO"
        } else {
            $script:moveFail++
            $failedMoveFiles.Add($file.FullName)
            Write-AppLog -Message "[$($Task.Index)/$total] KONVERSI OK ($($elapsedSec)s), GAGAL PINDAH $relLabel -> $($moveRes.ErrorMessage)" -Level "WARNING"
        }
    } else {
        $script:fail++
        $failedConvertFiles.Add($file.FullName)
        if (-not $SkipSound) { Invoke-BreakAudioAlert }
        $errDetail = ($stderrText -split "\r?\n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Last 1)
        if ([string]::IsNullOrWhiteSpace($errDetail)) {
            $errDetail = "exit=$exitCode"
        }
        Write-AppLog -Message "[$($Task.Index)/$total] GAGAL KONVERSI / FILE KOSONG ($($elapsedSec)s): $relLabel ($errDetail)" -Level "WARNING"
    }
}

$idx = 0
foreach ($file in $files) {
    $idx++
    $currentDir = $file.DirectoryName
    $outDir = Join-Path -Path $currentDir -ChildPath "Convert"
    $heicArchiveDir = Join-Path -Path $currentDir -ChildPath "Heic"

    Ensure-Directory -DirPath $outDir
    Ensure-Directory -DirPath $heicArchiveDir

    $outFile = Get-UniqueDestinationPath -TargetDir $outDir -FileName ($file.BaseName + ".jpg") -ReservedPaths $reservedPaths
    $movedFile = Get-UniqueDestinationPath -TargetDir $heicArchiveDir -FileName $file.Name -ReservedPaths $reservedPaths

    while ($activeTasks.Count -ge $MaxParallel) {
        $doneIdx = -1
        for ($i = 0; $i -lt $activeTasks.Count; $i++) {
            if ($activeTasks[$i].Process.HasExited) {
                $doneIdx = $i
                break
            }
        }
        if ($doneIdx -lt 0) {
            Start-Sleep -Milliseconds 150
            continue
        }
        $finished = $activeTasks[$doneIdx]
        $activeTasks.RemoveAt($doneIdx)
        Complete-HeicConversionTask -Task $finished
    }

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = "ffmpeg"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true
    $psi.Arguments = @(
        "-hide_banner",
        "-loglevel", "error",
        "-y",
        "-i", (Format-SafeProcessArg -Value $file.FullName),
        "-map_metadata", "0",
        "-q:v", "1",
        (Format-SafeProcessArg -Value $outFile)
    ) -join " "

    $proc = [System.Diagnostics.Process]::Start($psi)
    $activeTasks.Add([PSCustomObject]@{
        Index             = $idx
        File              = $file
        OutFile           = $outFile
        MovedFile         = $movedFile
        OrigCreationTime  = $file.CreationTime
        OrigLastWriteTime = $file.LastWriteTime
        StartedUtc        = [datetime]::UtcNow
        Process           = $proc
    })
}

foreach ($remaining in $activeTasks) {
    Complete-HeicConversionTask -Task $remaining
}

Write-AppLog -Message "Selesai konversi HEIC. Berhasil: $ok | Gagal konversi: $fail | Gagal pindah: $moveFail" -Level "INFO"

if ($failedConvertFiles.Count -gt 0) {
    Write-AppLog -Message "Daftar file gagal konversi:" -Level "WARNING"
    foreach ($f in $failedConvertFiles) {
        Write-AppLog -Message "  - $f" -Level "WARNING"
    }
}

if ($failedMoveFiles.Count -gt 0) {
    Write-AppLog -Message "Daftar file gagal pindah ke Heic:" -Level "WARNING"
    foreach ($f in $failedMoveFiles) {
        Write-AppLog -Message "  - $f" -Level "WARNING"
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
