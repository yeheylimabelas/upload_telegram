function Format-ConsoleLogLine {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARNING")]
        [string]$Level = "INFO"
    )

    $now = Get-Date
    $offset = $now.ToString("zzz")
    $ts = $now.ToString("yyyy-MM-dd HH:mm:ss") + " " + $offset
    return "[$ts] $Level : $Message"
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
}

function Format-JavaStreamLine {
    param(
        [string]$Line
    )

    if ($null -eq $Line) {
        return $null
    }

    $trimmed = $Line.TrimEnd("`r", "`n")
    if ($trimmed -match '^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{2}:\d{2})\]\s+(INFO|WARNING)\s*:') {
        return $trimmed
    }

    $level = "INFO"
    if ($trimmed -match '(?i)(gagal|error|exception|peringatan|warning|kosong|tidak ditemukan|batal)') {
        $level = "WARNING"
    }

    return (Format-ConsoleLogLine -Message $trimmed -Level $level)
}
