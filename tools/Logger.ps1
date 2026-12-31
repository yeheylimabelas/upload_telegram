function Protect-SensitiveLogText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }
    return [System.Text.RegularExpressions.Regex]::Replace(
        $Text,
        '\b\d{6,}:[A-Za-z0-9_-]{20,}\b',
        '[REDACTED_TOKEN]'
    )
}

function Initialize-SessionLogFile {
    if (-not [string]::IsNullOrWhiteSpace($script:SessionLogFile)) {
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $script:LogDir -PathType Container)) {
            New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null
        }
        $existingLogs = @(Get-ChildItem -LiteralPath $script:LogDir -Filter "session_*.log" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending)
        $cutoff = (Get-Date).AddDays(-14)
        for ($i = 0; $i -lt $existingLogs.Count; $i++) {
            $logItem = $existingLogs[$i]
            if ($i -ge $global:MaxLogSessionFiles -or $logItem.LastWriteTime -lt $cutoff) {
                Remove-Item -LiteralPath $logItem.FullName -Force -ErrorAction SilentlyContinue
            }
        }
        $stamp = (Get-Date).ToString("yyyyMMdd_HHmmss")
        $script:SessionLogFile = Join-Path -Path $script:LogDir -ChildPath "session_${stamp}_${PID}.log"
    } catch {
        if (-not $script:LogWriteWarningShown) {
            $script:LogWriteWarningShown = $true
            Write-Host "[PERINGATAN LOG] Gagal inisialisasi file log sesi: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

function Write-SessionLogLine {
    param([string]$FormattedLine)
    if ([string]::IsNullOrWhiteSpace($FormattedLine)) { return }
    Initialize-SessionLogFile
    if ([string]::IsNullOrWhiteSpace($script:SessionLogFile)) { return }
    try {
        $safeLine = Protect-SensitiveLogText -Text $FormattedLine
        [System.IO.File]::AppendAllText(
            $script:SessionLogFile,
            $safeLine + [Environment]::NewLine,
            [System.Text.UTF8Encoding]::new($false)
        )
    } catch {
        if (-not $script:LogWriteWarningShown) {
            $script:LogWriteWarningShown = $true
            Write-Host "[PERINGATAN LOG] Gagal menulis ke $($script:SessionLogFile): $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

function Format-ConsoleLogLine {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARNING")]
        [string]$Level = "INFO"
    )

    $now = Get-Date
    $offset = $now.ToString("zzz")
    $ts = $now.ToString("yyyy-MM-dd HH:mm:ss") + " " + $offset
    $safeMsg = Protect-SensitiveLogText -Text $Message
    return "[$ts] $Level : $safeMsg"
}

function Write-AppLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet("INFO", "WARNING")]
        [string]$Level = "INFO"
    )

    $formatted = Format-ConsoleLogLine -Message $Message -Level $Level
    if ($Level -eq "WARNING") {
        Write-Host $formatted -ForegroundColor Yellow
    } else {
        Write-Host $formatted
    }
    Write-SessionLogLine -FormattedLine $formatted
}

function Format-JavaStreamLine {
    param(
        [string]$Line
    )

    if ($null -eq $Line) {
        return $null
    }

    $trimmed = Protect-SensitiveLogText -Text ($Line.TrimEnd("`r", "`n"))
    if ($trimmed -match '^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{2}:\d{2})\]\s+(INFO|WARNING)\s*:') {
        return $trimmed
    }

    $level = "INFO"
    if ($trimmed -match '(?i)(gagal|error|exception|peringatan|warning|kosong|tidak ditemukan|batal)') {
        $level = "WARNING"
    }

    return (Format-ConsoleLogLine -Message $trimmed -Level $level)
}
