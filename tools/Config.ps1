$script:WorkDir  = "D:\90124310\Documents\Solution\UploadTelegram"
$script:SrcDir   = Join-Path -Path $script:WorkDir -ChildPath "src"
$script:BuildDir = Join-Path -Path $script:WorkDir -ChildPath "build"
$script:EnvFile  = Join-Path -Path $script:WorkDir -ChildPath ".env"

# Boolean Sound (ubah ke $true atau $false sesuai kebutuhan)
$global:PlaySucceeddSound  = $true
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

# Jeda minimal (detik) agar suara retry tidak spam saat sinyal mati lama
$global:RetrySoundCooldownSeconds = 15

$script:HadRetryFailureInSession = $false
$script:LastRetrySoundUtc = [datetime]::MinValue
