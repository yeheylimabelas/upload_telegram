function Get-JavaClasspath {
    $libsDir = Join-Path -Path $script:WorkDir -ChildPath "libs"
    $jarFiles = @(Get-ChildItem -LiteralPath $libsDir -Filter "*.jar" -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    if ($jarFiles.Count -eq 0) {
        return $null
    }
    return ((@($script:BuildDir) + $jarFiles) -join ";")
}

function Get-JavaBuildSourceHash {
    param(
        [System.IO.FileInfo[]]$JavaFiles,
        [System.IO.FileInfo[]]$JarFiles
    )

    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($jf in ($JavaFiles | Sort-Object Name)) {
        $parts.Add("J:$($jf.Name):$($jf.Length):$($jf.LastWriteTimeUtc.Ticks)")
    }
    foreach ($jar in ($JarFiles | Sort-Object Name)) {
        $parts.Add("L:$($jar.Name):$($jar.Length):$($jar.LastWriteTimeUtc.Ticks)")
    }
    $raw = $parts -join "|"
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($raw))
        return ([System.BitConverter]::ToString($bytes)).Replace("-", "")
    } finally {
        $sha.Dispose()
    }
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

    $libsDir = Join-Path -Path $script:WorkDir -ChildPath "libs"
    $jarFiles = @(Get-ChildItem -LiteralPath $libsDir -Filter "*.jar" -File -ErrorAction SilentlyContinue)
    $hashFile = Join-Path -Path $script:BuildDir -ChildPath ".src.hash"
    $currentHash = Get-JavaBuildSourceHash -JavaFiles $javaFiles -JarFiles $jarFiles

    if (-not $Force) {
        $classFiles = @(Get-ChildItem -LiteralPath $script:BuildDir -Filter "*.class" -File -ErrorAction SilentlyContinue)
        $savedHash = if (Test-Path -LiteralPath $hashFile -PathType Leaf) {
            (Get-Content -LiteralPath $hashFile -Raw -ErrorAction SilentlyContinue).Trim()
        } else {
            ""
        }
        if ($classFiles.Count -gt 0 -and $savedHash -eq $currentHash) {
            Write-AppLog -Message "Skip compile Java (hash src\*.java dan libs\*.jar cocok)." -Level "INFO"
            return $true
        }
    }

    Get-ChildItem -LiteralPath $script:BuildDir -Filter "*.class" -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $cpString = Get-JavaClasspath
    if ([string]::IsNullOrWhiteSpace($cpString)) {
        Write-Host "File .jar kosong di $libsDir"
        return $false
    }

    $sourcePaths = @($javaFiles | ForEach-Object { $_.FullName })
    & javac -encoding UTF-8 -d $script:BuildDir -cp $cpString $sourcePaths
    if ($LASTEXITCODE -eq 0) {
        [System.IO.File]::WriteAllText($hashFile, $currentHash, [System.Text.UTF8Encoding]::new($false))
        return $true
    }
    return $false
}

function Invoke-TelegramUploaderJava {
    param(
        [string]$FolderPath,
        [string]$Mode
    )

    Set-Location -LiteralPath $script:WorkDir
    Import-DotEnvToProcess -EnvFilePath $script:EnvFile
    [System.Environment]::SetEnvironmentVariable("DEVICE_FOLDERS", ($global:DeviceFolderNames -join ";"), "Process")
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
        Write-SessionLogLine -FormattedLine $logLine

        if ($rawLine -match 'GAGAL_RETRY_TELEGRAM:') {
            Invoke-RetryAudioAlert
        } elseif ($rawLine -match 'Berhasil terkirim:' -or $rawLine -match '^Terkirim pesan ') {
            Play-SuccessSound
            if ($script:HadRetryFailureInSession) {
                $script:HadRetryFailureInSession = $false
                Play-LetsGo
            }
        }
    }
    return [int]$LASTEXITCODE
}
