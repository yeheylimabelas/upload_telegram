$script:WorkDir  = Split-Path -Path $PSScriptRoot -Parent
$script:SrcDir   = Join-Path -Path $script:WorkDir -ChildPath "src"
$script:BuildDir = Join-Path -Path $script:WorkDir -ChildPath "build"
$script:EnvFile  = Join-Path -Path $script:WorkDir -ChildPath ".env"
$script:LogDir   = Join-Path -Path $script:WorkDir -ChildPath ".logs"
$script:SessionLogFile = $null
$script:LogWriteWarningShown = $false
$script:AudioWarningShown = $false

# Konstanta Folder Perangkat & Staging
$global:DeviceFolderNames = @("HP Ervin", "HP Novivi")
$global:BigPhotoFolderMap = @{
    "foto besar hp ervin"    = "HP Ervin"
    "foto besar hp novivi"   = "HP Novivi"
    "file dimensi hp ervin"  = "HP Ervin"
    "file dimensi hp novivi" = "HP Novivi"
}
$global:StagingFolderNames = @(
    "Convert",
    "Heic",
    "Heic to Jpg",
    "Video Besar",
    "Foto Besar HP Ervin",
    "Foto Besar HP Novivi",
    "File Dimensi HP Ervin",
    "File Dimensi HP Novivi"
)
$global:IgnoredFolderNamesLower = @($global:StagingFolderNames | ForEach-Object { $_.ToLowerInvariant() })

# Boolean Sound (ubah ke $true atau $false sesuai kebutuhan)
$global:PlaySuccessSound   = $true
$global:PlayBreakSound     = $true
$global:PlayCompletedSound = $true
$global:PlayRetry          = $true
$global:PlayLetsGo         = $true

# Path File Sound (ubah relatif terhadap folder proyek sesuai kebutuhan)
$global:SoundSucceedPath   = "sound\ding.mp3"
$global:SoundBreakPath     = "sound\fahhhh-loud.mp3"
$global:SoundCompletedPath = "sound\children-yey-sfx.mp3"
$global:SoundRetryPath     = "sound\bf-retry-sfx.mp3"
$global:SoundLetsGoPath    = "sound\csgo-okay-lets-go.mp3"

# Jeda minimal (detik) agar suara retry/error tidak spam & batas konfigurasi terpusat
$global:RetrySoundCooldownSeconds = 15
$global:MaxFileMoveRetry = 3
$global:MinFreeDiskBytes = 2GB
$global:MaxLogSessionFiles = 30
$global:DefaultHeicMaxParallel = [Math]::Min(4, [Math]::Max(2, [int]([Environment]::ProcessorCount / 2)))

$script:HadRetryFailureInSession = $false
$script:LastRetrySoundUtc = [datetime]::MinValue
$script:LastBreakSoundUtc = [datetime]::MinValue
