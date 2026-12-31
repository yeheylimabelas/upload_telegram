Add-Type -AssemblyName PresentationCore -ErrorAction SilentlyContinue
$script:AudioPlayers = [System.Collections.Generic.List[System.Windows.Media.MediaPlayer]]::new()

function Resolve-SoundFile {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$CandidateRelativePaths
    )

    foreach ($rel in $CandidateRelativePaths) {
        if ([string]::IsNullOrWhiteSpace($rel)) { continue }
        $candidates = @(
            (Join-Path -Path $script:WorkDir -ChildPath $rel),
            (Join-Path -Path $PSScriptRoot -ChildPath $rel),
            (Join-Path -Path (Get-Location).Path -ChildPath $rel)
        )
        $found = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
        if ($found) {
            return $found
        }
    }
    return $null
}

function Invoke-PlaySoundNonBlocking {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SoundFullPath
    )

    try {
        if (-not (Test-Path -LiteralPath $SoundFullPath -PathType Leaf)) {
            return
        }

        $player = New-Object System.Windows.Media.MediaPlayer
        $player.Open([Uri]$SoundFullPath)
        $player.Volume = 1.0
        $player.Play()
        $script:AudioPlayers.Add($player)

        if ($script:AudioPlayers.Count -gt 20) {
            $old = $script:AudioPlayers[0]
            $script:AudioPlayers.RemoveAt(0)
            try {
                $old.Stop()
                $old.Close()
            } catch {
            }
        }
    } catch {
        if (-not $script:AudioWarningShown) {
            $script:AudioWarningShown = $true
            Write-AppLog -Message "Gagal memutar audio ($SoundFullPath): $($_.Exception.Message)" -Level "WARNING"
        }
    }
}

function Play-SuccessSound {
    if (-not $global:PlaySuccessSound) { return }
    $path = Resolve-SoundFile -CandidateRelativePaths @($global:SoundSucceedPath)
    if ($path) { Invoke-PlaySoundNonBlocking -SoundFullPath $path }
}

function Play-BreakSound {
    param([switch]$WaitBeforeExit)
    if (-not $global:PlayBreakSound) { return }
    $path = Resolve-SoundFile -CandidateRelativePaths @($global:SoundBreakPath)
    if ($path) {
        Invoke-PlaySoundNonBlocking -SoundFullPath $path
        if ($WaitBeforeExit) { Start-Sleep -Milliseconds 1800 }
    }
}

function Play-CompletedSound {
    param([switch]$WaitBeforeExit)
    if (-not $global:PlayCompletedSound) { return }
    $path = Resolve-SoundFile -CandidateRelativePaths @($global:SoundCompletedPath)
    if ($path) {
        Invoke-PlaySoundNonBlocking -SoundFullPath $path
        if ($WaitBeforeExit) { Start-Sleep -Milliseconds 1800 }
    }
}

function Play-Retry {
    if (-not $global:PlayRetry) { return }
    $path = Resolve-SoundFile -CandidateRelativePaths @($global:SoundRetryPath)
    if ($path) { Invoke-PlaySoundNonBlocking -SoundFullPath $path }
}

function Play-LetsGo {
    if (-not $global:PlayLetsGo) { return }
    $path = Resolve-SoundFile -CandidateRelativePaths @($global:SoundLetsGoPath)
    if ($path) { Invoke-PlaySoundNonBlocking -SoundFullPath $path }
}

function Invoke-BreakAudioAlert {
    $nowUtc = [datetime]::UtcNow
    $elapsed = ($nowUtc - $script:LastBreakSoundUtc).TotalSeconds
    if ($elapsed -ge $global:RetrySoundCooldownSeconds) {
        $script:LastBreakSoundUtc = $nowUtc
        Play-BreakSound
    }
}

function Invoke-RetryAudioAlert {
    $nowUtc = [datetime]::UtcNow
    if (-not $script:HadRetryFailureInSession) {
        $script:HadRetryFailureInSession = $true
        $script:LastRetrySoundUtc = $nowUtc
        Play-BreakSound
        return
    }

    $elapsed = ($nowUtc - $script:LastRetrySoundUtc).TotalSeconds
    if ($elapsed -ge $global:RetrySoundCooldownSeconds) {
        $script:LastRetrySoundUtc = $nowUtc
        Play-Retry
    }
}
