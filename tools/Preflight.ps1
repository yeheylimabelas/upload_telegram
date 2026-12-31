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

function Assert-MinimumFreeDiskSpace {
    param(
        [string[]]$TargetPaths,
        [long]$MinFreeBytes = $global:MinFreeDiskBytes
    )

    foreach ($checkPath in $TargetPaths) {
        if ([string]::IsNullOrWhiteSpace($checkPath)) { continue }
        $qualifier = Split-Path -Path $checkPath -Qualifier -ErrorAction SilentlyContinue
        if ([string]::IsNullOrWhiteSpace($qualifier)) { continue }
        $driveLetter = $qualifier.TrimEnd(':')
        if ([string]::IsNullOrWhiteSpace($driveLetter)) { continue }

        $driveInfo = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
        if ($null -ne $driveInfo -and $driveInfo.Free -lt $MinFreeBytes) {
            $freeGb = [Math]::Round($driveInfo.Free / 1GB, 2)
            $minGb = [Math]::Round($MinFreeBytes / 1GB, 2)
            Write-AppLog -Message "GAGAL: Sisa ruang di drive ${driveLetter}: tinggal $freeGb GB (< $minGb GB batas aman). Proses dihentikan." -Level "WARNING"
            return $false
        }
    }
    return $true
}
