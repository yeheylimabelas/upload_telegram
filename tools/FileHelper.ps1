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
        [string]$FileName,
        [System.Collections.Generic.HashSet[string]]$ReservedPaths
    )

    $candidate = Join-Path -Path $TargetDir -ChildPath $FileName
    $isTaken = (Test-Path -LiteralPath $candidate) -or ($null -ne $ReservedPaths -and $ReservedPaths.Contains($candidate))
    if (-not $isTaken) {
        if ($null -ne $ReservedPaths) { [void]$ReservedPaths.Add($candidate) }
        return $candidate
    }

    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    $extension = [System.IO.Path]::GetExtension($FileName)
    $counter = 1

    while ($true) {
        $newName = "$baseName ($counter)$extension"
        $nextCandidate = Join-Path -Path $TargetDir -ChildPath $newName
        $nextTaken = (Test-Path -LiteralPath $nextCandidate) -or ($null -ne $ReservedPaths -and $ReservedPaths.Contains($nextCandidate))
        if (-not $nextTaken) {
            if ($null -ne $ReservedPaths) { [void]$ReservedPaths.Add($nextCandidate) }
            return $nextCandidate
        }
        $counter++
    }
}

function Get-FilesSkippingDirs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [string[]]$SkipDirNamesLower = @()
    )

    $results = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    $queue = New-Object System.Collections.Generic.Queue[string]
    $queue.Enqueue($RootDir)

    while ($queue.Count -gt 0) {
        $currentDir = $queue.Dequeue()
        try {
            $dirInfo = [System.IO.DirectoryInfo]::new($currentDir)
            foreach ($file in $dirInfo.GetFiles()) {
                $results.Add($file)
            }
            foreach ($subDir in $dirInfo.GetDirectories()) {
                if (($subDir.Attributes -band [System.IO.FileAttributes]::Hidden) -or
                    ($subDir.Attributes -band [System.IO.FileAttributes]::System)) {
                    continue
                }
                $subNameLower = $subDir.Name.Trim().ToLowerInvariant()
                if ($SkipDirNamesLower -contains $subNameLower) {
                    continue
                }
                $queue.Enqueue($subDir.FullName)
            }
        } catch {
            Write-AppLog -Message "Gagal membaca isi folder '$currentDir': $($_.Exception.Message)" -Level "WARNING"
        }
    }

    return $results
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

function Invoke-MoveItemWithRetry {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,
        [Parameter(Mandatory = $true)]
        [string]$DestinationPath,
        [int]$MaxAttempts = $global:MaxFileMoveRetry,
        [switch]$SkipSound
    )

    $expectedSize = -1L
    try {
        $srcItem = Get-Item -LiteralPath $SourcePath -ErrorAction Stop
        if (-not $srcItem.PSIsContainer) {
            $expectedSize = [long]$srcItem.Length
        }
    } catch {
        return [PSCustomObject]@{ Success = $false; ErrorMessage = $_.Exception.Message }
    }

    $lastErr = ""
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            Move-Item -LiteralPath $SourcePath -Destination $DestinationPath -ErrorAction Stop
            if ($expectedSize -ge 0L) {
                $destItem = Get-Item -LiteralPath $DestinationPath -ErrorAction Stop
                if ([long]$destItem.Length -ne $expectedSize) {
                    throw "Ukuran file tujuan ($([long]$destItem.Length)) tidak cocok dengan sumber ($expectedSize)."
                }
            }
            return [PSCustomObject]@{ Success = $true; ErrorMessage = "" }
        } catch {
            $lastErr = $_.Exception.Message
            if (-not $SkipSound) { Invoke-BreakAudioAlert }
            if (Test-IsPermanentFileError -ErrorRecord $_) {
                break
            }
            if ($attempt -lt $MaxAttempts) {
                Start-Sleep -Milliseconds (1000 * $attempt)
            }
        }
    }
    return [PSCustomObject]@{ Success = $false; ErrorMessage = $lastErr }
}