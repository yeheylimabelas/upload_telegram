function Import-DotEnvToProcess {
    param(
        [string]$EnvFilePath = $script:EnvFile
    )

    if (-not (Test-Path -LiteralPath $EnvFilePath -PathType Leaf)) {
        Play-BreakSound
        throw "File .env tidak ditemukan di $EnvFilePath."
    }

    $rawText = [System.IO.File]::ReadAllText($EnvFilePath, [System.Text.UTF8Encoding]::new($false))
    $lines = $rawText -split "\r?\n"
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.StartsWith("#")) {
            continue
        }
        $idx = $trimmed.IndexOf("=")
        if ($idx -le 0) {
            continue
        }
        $key = $trimmed.Substring(0, $idx).Trim()
        $val = $trimmed.Substring($idx + 1).Trim()
        if (($val.StartsWith('"') -and $val.EndsWith('"')) -or ($val.StartsWith("'") -and $val.EndsWith("'"))) {
            if ($val.Length -ge 2) {
                $val = $val.Substring(1, $val.Length - 2)
            }
        }
        [System.Environment]::SetEnvironmentVariable($key, $val, "Process")
    }

    $botToken = [System.Environment]::GetEnvironmentVariable("BOT_TOKEN", "Process")
    if ([string]::IsNullOrWhiteSpace($botToken)) {
        Play-BreakSound
        throw "BOT_TOKEN kosong. Wajib isi."
    }

    $chatId = [System.Environment]::GetEnvironmentVariable("CHAT_ID", "Process")
    if ([string]::IsNullOrWhiteSpace($chatId)) {
        Play-BreakSound
        throw "CHAT_ID kosong. Wajib isi."
    }

    $threadId = [System.Environment]::GetEnvironmentVariable("MESSAGE_THREAD_ID", "Process")
    if ([string]::IsNullOrWhiteSpace($threadId)) {
        Play-BreakSound
        throw "MESSAGE_THREAD_ID kosong. Wajib isi."
    }
}

function Clear-EnvMessageThreadId {
    param(
        [string]$EnvFilePath = $script:EnvFile
    )

    if (-not (Test-Path -LiteralPath $EnvFilePath -PathType Leaf)) {
        Write-Host "[INFO] File .env tidak ditemukan untuk mengosongkan MESSAGE_THREAD_ID." -ForegroundColor DarkYellow
        return
    }

    try {
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        $rawText = [System.IO.File]::ReadAllText($EnvFilePath, $utf8NoBom)
        $lines = $rawText -split "\r?\n"
        $foundKey = $false
        $updatedLines = foreach ($line in $lines) {
            if ($line -match '^\s*MESSAGE_THREAD_ID\s*=') {
                $foundKey = $true
                "MESSAGE_THREAD_ID="
            } else {
                $line
            }
        }

        if (-not $foundKey) {
            $updatedLines = @($updatedLines) + "MESSAGE_THREAD_ID="
        }

        $newContent = ($updatedLines -join [Environment]::NewLine)
        [System.IO.File]::WriteAllText($EnvFilePath, $newContent, $utf8NoBom)
        Write-Host "[RESET ENV] MESSAGE_THREAD_ID di .env berhasil dikosongkan." -ForegroundColor Green
    } catch {
        Write-Host "[GAGAL RESET ENV] Tidak bisa mengosongkan MESSAGE_THREAD_ID -> $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
