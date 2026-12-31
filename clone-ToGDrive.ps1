param(
    [string]$SourceDir = $PSScriptRoot,
    [string]$DestDir   = (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath ((Split-Path -Path $PSScriptRoot -Leaf) + "GDrive"))
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$SourceRoot = (Resolve-Path -LiteralPath $SourceDir).Path.TrimEnd('\')
$DestRoot   = $DestDir.TrimEnd('\')

# File helper/skrip duplikasi yang selalu diabaikan (case-insensitive)
$alwaysExcludeFiles = @("clone-ToGDrive.ps1")

$gitignorePath = Join-Path $SourceRoot ".gitignore"
if (-not (Test-Path -LiteralPath $gitignorePath)) {
    throw "File .gitignore tidak ditemukan di: $gitignorePath"
}

function Convert-GitignorePatternToWildcard {
    param([string]$RawLine)

    $line = $RawLine.Trim()
    if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith("#")) {
        return $null
    }

    $negated = $false
    if ($line.StartsWith("!")) {
        $negated = $true
        $line = $line.Substring(1).Trim()
    }

    $dirOnly = $line.EndsWith("/")
    $anchored = $line.StartsWith("/")
    $clean = $line.Trim("/")

    if ([string]::IsNullOrWhiteSpace($clean)) {
        return $null
    }

    $glob = $clean -replace '\*\*', '*'

    [PSCustomObject]@{
        Negated  = $negated
        DirOnly  = $dirOnly
        HasSlash = ($clean -match '/')
        Pattern  = $glob
    }
}

$rules = Get-Content -LiteralPath $gitignorePath | ForEach-Object {
    Convert-GitignorePatternToWildcard $_
} | Where-Object { $_ -ne $null }

function Test-IsIgnored {
    param(
        [string]$RelativePath,
        [bool]$IsDirectory
    )

    $norm = ($RelativePath -replace '\\', '/').Trim('/')
    if ([string]::IsNullOrWhiteSpace($norm)) {
        return $false
    }

    $parts = $norm.Split('/')
    $leafName = $parts[-1]

    if (-not $IsDirectory) {
        foreach ($excludedFile in $alwaysExcludeFiles) {
            if ($leafName -ieq $excludedFile) {
                return $true
            }
        }
    }

    if ($parts -contains ".git") {
        return $true
    }

    $ignored = $false

    foreach ($rule in $rules) {
        if ($rule.DirOnly -and (-not $IsDirectory)) {
            continue
        }

        $matched = if ($rule.HasSlash) {
            $norm -like $rule.Pattern
        } else {
            ($leafName -like $rule.Pattern) -or ($norm -like $rule.Pattern)
        }

        if ($matched) {
            $ignored = -not $rule.Negated
        }
    }

    return $ignored
}

if (-not (Test-Path -LiteralPath $DestRoot)) {
    New-Item -ItemType Directory -Path $DestRoot -Force | Out-Null
}

$copiedFiles = 0
$skippedItems = 0

Get-ChildItem -LiteralPath $SourceRoot -Recurse -Force | ForEach-Object {
    $rel = $_.FullName.Substring($SourceRoot.Length).TrimStart('\')
    $isDir = $_.PSIsContainer

    if (Test-IsIgnored -RelativePath $rel -IsDirectory $isDir) {
        $skippedItems++
        return
    }

    $targetPath = Join-Path $DestRoot $rel

    if ($isDir) {
        if (-not (Test-Path -LiteralPath $targetPath)) {
            New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
        }
    } else {
        $targetDir = Split-Path -Path $targetPath -Parent
        if (-not (Test-Path -LiteralPath $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }

        if ($_.Extension -ieq ".ps1") {
            $targetPath = [System.IO.Path]::ChangeExtension($targetPath, ".txt")
        }

        Copy-Item -LiteralPath $_.FullName -Destination $targetPath -Force
        $copiedFiles++
    }
}

Write-Host "Selesai!" -ForegroundColor Green
Write-Host "Folder tujuan : $DestRoot"
Write-Host "File disalin  : $copiedFiles"
Write-Host "Item diabaikan: $skippedItems"