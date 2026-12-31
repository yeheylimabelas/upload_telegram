function Test-RequiredCommands {
    param(
        [string[]]$Commands = @("java", "javac", "ffmpeg")
    )

    $missing = @()
    foreach ($cmd in $Commands) {
        if ($null -eq (Get-Command $cmd -ErrorAction SilentlyContinue)) {
            $missing += $cmd
        }
    }

    if ($missing.Count -gt 0) {
        Write-AppLog -Message ("Perintah wajib tidak ditemukan di PATH: " + ($missing -join ", ")) -Level "WARNING"
        return $false
    }
    return $true
}

function Get-JavaClasspath {
    $libsDir = Join-Path -Path $script:WorkDir -ChildPath "libs"
    $jarFiles = @(Get-ChildItem -LiteralPath $libsDir -Filter "*.jar" -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    if ($jarFiles.Count -eq 0) {
        return $null
    }
    return ((@($script:BuildDir) + $jarFiles) -join ";")
}

function Compile-TelegramUploaderJava {
    param(
        [switch]$Force
    )

    Set-Location -LiteralPath $script:WorkDir
    Ensure-Directory -DirPath $script:BuildDir

    $javaFiles = @(Get-ChildItem -LiteralPath $script:SrcDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ieq ".java" })
    if ($javaFiles.Count -eq 0) {
        Write-Host "Tidak ada file .java di $script:SrcDir"
        return $false
    }

    if (-not $Force) {
        $classFiles = @(Get-ChildItem -LiteralPath $script:BuildDir -Filter "*.class" -File -ErrorAction SilentlyContinue)
        if ($classFiles.Count -gt 0) {
            $newestJava = ($javaFiles | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
            $oldestClass = ($classFiles | Sort-Object LastWriteTimeUtc | Select-Object -First 1).LastWriteTimeUtc
            if ($oldestClass -ge $newestJava) {
                Write-AppLog -Message "Skip compile Java (tidak ada perubahan di src\*.java)." -Level "INFO"
                return $true
            }
        }
    }

    $cpString = Get-JavaClasspath
    if ([string]::IsNullOrWhiteSpace($cpString)) {
        Write-Host "File .jar kosong di $(Join-Path -Path $script:WorkDir -ChildPath 'libs')"
        return $false
    }

    $sourcePaths = @($javaFiles | ForEach-Object { $_.FullName })
    & javac -encoding UTF-8 -d $script:BuildDir -cp $cpString $sourcePaths
    return ($LASTEXITCODE -eq 0)
}

function Invoke-TelegramUploaderJava {
    param(
        [string]$FolderPath,
        [string]$Mode
    )

    Set-Location -LiteralPath $script:WorkDir
    Import-DotEnvToProcess -EnvFilePath $script:EnvFile
    $script:HadRetryFailureInSession = $false
    $script:LastRetrySoundUtc = [datetime]::MinValue

    $cp = Get-JavaClasspath
    if ([string]::IsNullOrWhiteSpace($cp)) {
        $cp = $script:BuildDir
    }

    if ([string]::IsNullOrWhiteSpace($FolderPath)) {
        $FolderPath = Resolve-ValidFolderInput -PromptMessage "Input nama path folder" -SkipSound
        if ($null -eq $FolderPath) {
            return 1
        }
    }

    if ([string]::IsNullOrWhiteSpace($Mode)) {
        Write-Host "Pilih mode kirim:"
        Write-Host "1 = Kirim by File"
        Write-Host "2 = Kirim by Foto/Video"
        $Mode = (Read-Host "Masukkan pilihan (1/2)").Trim()
        if ($Mode -ne "1" -and $Mode -ne "2") {
            Write-Host "Pilihan salah. Harus 1 atau 2." -ForegroundColor Red
            return 1
        }
    }

    $javaArgs = @(
        "-Dfile.encoding=UTF-8",
        "-Dstdout.encoding=UTF-8",
        "-Dstderr.encoding=UTF-8",
        "-cp",
        $cp,
        "TelegramSequentialUploader",
        $FolderPath,
        $Mode
    )

    & java $javaArgs 2>&1 | ForEach-Object {
        $rawLine = $_.ToString()
        $logLine = Format-JavaStreamLine -Line $rawLine
        if ($logLine -match '\]\s+WARNING\s*:') {
            Write-Host $logLine -ForegroundColor Yellow
        } else {
            Write-Host $logLine
        }

        if ($rawLine -match 'GAGAL_RETRY_TELEGRAM:') {
            Invoke-RetryAudioAlert
        } elseif ($rawLine -match 'Berhasil terkirim:' -or $rawLine -match '^Terkirim pesan ') {
            Play-SucceeddSound
            if ($script:HadRetryFailureInSession) {
                $script:HadRetryFailureInSession = $false
                Play-LetsGo
            }
        }
    }
    return [int]$LASTEXITCODE
}
