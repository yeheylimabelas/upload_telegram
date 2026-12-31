$projectRoot = Split-Path -Path $PSScriptRoot -Parent
$toolsDir = Join-Path -Path $projectRoot -ChildPath "tools"
$toolModules = @(
    "Config.ps1",
    "Sound.ps1",
    "Logger.ps1",
    "Env.ps1",
    "Preflight.ps1",
    "FileHelper.ps1",
    "JavaRunner.ps1"
)

foreach ($module in $toolModules) {
    $modulePath = Join-Path -Path $toolsDir -ChildPath $module
    if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
        throw "Modul wajib tidak ditemukan: $modulePath"
    }
    . $modulePath
}
