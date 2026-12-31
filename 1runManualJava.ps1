. (Join-Path -Path $PSScriptRoot -ChildPath "Common.ps1")

Import-DotEnvToProcess -EnvFilePath $script:EnvFile
Write-AppLog -Message "Validasi .env dan MESSAGE_THREAD_ID berhasil." -Level "INFO"

Write-Host "1. Compiling Java (src -> build)..." -ForegroundColor Cyan
if (-not (Compile-TelegramUploaderJava)) {
    Write-Host "Compile gagal." -ForegroundColor Red
    Play-BreakSound -WaitBeforeExit
    exit 1
}

Write-Host "2. Running TelegramSequentialUploader (Manual)..." -ForegroundColor Cyan
$exitCode = Invoke-TelegramUploaderJava
Write-Host "3. Selesai (exit code: $exitCode)." -ForegroundColor Cyan

if ($exitCode -ne 0) {
    Play-BreakSound -WaitBeforeExit
    exit $exitCode
}

Play-CompletedSound -WaitBeforeExit
exit 0