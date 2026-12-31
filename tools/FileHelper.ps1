function Test-IsLargeOrMediumFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    return [System.Text.RegularExpressions.Regex]::IsMatch(
        $baseName,
        '\s*\((Large|Medium)\)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
}

function Get-UniqueDestinationPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetDir,
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $candidate = Join-Path -Path $TargetDir -ChildPath $FileName
    if (-not (Test-Path -LiteralPath $candidate)) {
        return $candidate
    }

    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    $extension = [System.IO.Path]::GetExtension($FileName)
    $counter = 1

    while ($true) {
        $newName = "$baseName ($counter)$extension"
        $nextCandidate = Join-Path -Path $TargetDir -ChildPath $newName
        if (-not (Test-Path -LiteralPath $nextCandidate)) {
            return $nextCandidate
        }
        $counter++
    }
}

function Ensure-Directory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DirPath
    )

    if (-not (Test-Path -LiteralPath $DirPath -PathType Container)) {
        New-Item -ItemType Directory -Path $DirPath -Force | Out-Null
    }
}

function Resolve-ValidFolderInput {
    param(
        [string]$InputPath,
        [Parameter(Mandatory = $true)]
        [string]$PromptMessage,
        [switch]$SkipSound
    )

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        $InputPath = Read-Host $PromptMessage
    }

    $cleaned = $InputPath.Trim().Trim('"').Trim("'")
    if (-not (Test-Path -LiteralPath $cleaned -PathType Container)) {
        Write-Host "Path folder tidak valid: $cleaned" -ForegroundColor Red
        if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
        return $null
    }

    $resolved = (Resolve-Path -LiteralPath $cleaned).Path.TrimEnd('\', '/')
    $rootPath = ([System.IO.Path]::GetPathRoot($resolved)).TrimEnd('\', '/')
    $blockedPaths = @(
        $rootPath,
        $env:SystemRoot,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)}
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.TrimEnd('\', '/') }

    foreach ($blocked in $blockedPaths) {
        if ($resolved.Equals($blocked, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Host "Path ditolak demi keamanan (root drive / folder sistem): $resolved" -ForegroundColor Red
            if (-not $SkipSound) { Play-BreakSound -WaitBeforeExit }
            return $null
        }
    }

    return $resolved
}

function Test-IsPermanentFileError {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)

    $msg = if ($null -ne $ErrorRecord -and $null -ne $ErrorRecord.Exception) {
        $ErrorRecord.Exception.Message
    } else {
        ""
    }

    $patterns = @(
        "PathTooLongException",
        "path is too long",
        "The filename or extension is too long",
        "UnauthorizedAccessException",
        "Access to the path .* is denied",
        "DirectoryNotFoundException",
        "FileNotFoundException"
    )

    foreach ($pat in $patterns) {
        if ($msg -match $pat) {
            return $true
        }
    }
    return $false
}