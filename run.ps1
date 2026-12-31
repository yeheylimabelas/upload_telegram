param(
    [Parameter(Position = 0)]
    [string]$Choice,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$PassThruArgs
)

$scriptsDir = Join-Path -Path $PSScriptRoot -ChildPath "scripts"
$menuMap = @{
    "1" = @{ Name = "1runManualJava.ps1"; Label = "1. Manual Java Uploader" }
    "2" = @{ Name = "2runConvertHeicToJpg.ps1"; Label = "2. Convert HEIC ke JPG" }
    "3" = @{ Name = "3runAfterCompletedUploadAll.ps1"; Label = "3. Cleanup Setelah Upload Selesai" }
    "4" = @{ Name = "4runLargeFileSplitter.ps1"; Label = "4. Sisir Video / Foto Besar" }
    "5" = @{ Name = "5runAutoAll.ps1"; Label = "5. Auto All (Tahap 0 sampai 5)" }
}

if ([string]::IsNullOrWhiteSpace($Choice)) {
    Write-Host ""
    Write-Host "=== UploadTelegram Launcher ===" -ForegroundColor Cyan
    foreach ($k in @("1", "2", "3", "4", "5")) {
        Write-Host ("  " + $menuMap[$k].Label)
    }
    Write-Host ""
    $Choice = (Read-Host "Pilih skrip (1-5)").Trim()
} else {
    $Choice = $Choice.Trim()
}

if (-not $menuMap.ContainsKey($Choice)) {
    Write-Host "Pilihan tidak valid: '$Choice'. Masukkan angka 1 sampai 5." -ForegroundColor Red
    exit 1
}

$targetScript = Join-Path -Path $scriptsDir -ChildPath $menuMap[$Choice].Name
if (-not (Test-Path -LiteralPath $targetScript -PathType Leaf)) {
    Write-Host "File skrip tidak ditemukan: $targetScript" -ForegroundColor Red
    exit 1
}

if ($PassThruArgs -and $PassThruArgs.Count -gt 0) {
    & $targetScript @PassThruArgs
} else {
    & $targetScript
}
exit $LASTEXITCODE
