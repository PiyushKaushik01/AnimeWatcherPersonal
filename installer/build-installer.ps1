# Builds dist\AnimeWatcher-<version>-Setup.exe from the staged release with NSIS.
#
# Usage (from anywhere):
#   powershell -ExecutionPolicy Bypass -File installer\build-installer.ps1
#
# NSIS is located from $env:MAKENSIS, the usual install folders, or
# installer\.tools\nsis-3.11\makensis.exe. If missing it downloads the portable
# NSIS zip there once, so no system-wide install or admin rights are needed.

$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$pubspec = Join-Path $root 'AnimeDesktop\pubspec.yaml'
$version = (Select-String -Path $pubspec -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' |
    Select-Object -First 1).Matches[0].Groups[1].Value
if (-not $version) { throw "Could not read the version from $pubspec" }
$fileVersion = if ($version.Split('.').Count -ge 4) { $version } else { "$version.0" }

$stage = Join-Path $root "dist\AnimeWatcher-$version-win64"
$icon = Join-Path $root 'AnimeDesktop\windows\runner\resources\app_icon.ico'
$outFile = Join-Path $root "dist\AnimeWatcher-$version-Setup.exe"
$script = Join-Path $PSScriptRoot 'AnimeWatcher.nsi'

foreach ($required in @($stage, $icon, $script)) {
    if (-not (Test-Path $required)) {
        throw "Missing required path: $required. Stage the release first (dist\AnimeWatcher-$version-win64)."
    }
}

function Find-Makensis {
    $candidates = @(
        $env:MAKENSIS,
        "$env:ProgramFiles(x86)\NSIS\makensis.exe",
        "$env:ProgramFiles\NSIS\makensis.exe",
        (Join-Path $PSScriptRoot '.tools\nsis-3.11\makensis.exe'),
        (Join-Path $env:TEMP 'opencode\nsis\nsis-3.11\makensis.exe')
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path $candidate)) { return $candidate }
    }
    return $null
}

$makensis = Find-Makensis
if (-not $makensis) {
    $tools = Join-Path $PSScriptRoot '.tools'
    $zip = Join-Path $tools 'nsis-3.11.zip'
    New-Item -ItemType Directory -Force -Path $tools | Out-Null
    Write-Host 'Downloading portable NSIS 3.11...'
    & curl.exe -L -s -S -o $zip 'https://downloads.sourceforge.net/project/nsis/NSIS%203/3.11/nsis-3.11.zip'
    if ($LASTEXITCODE -ne 0) { throw 'NSIS download failed.' }
    Expand-Archive -Path $zip -DestinationPath $tools -Force
    $makensis = Join-Path $tools 'nsis-3.11\makensis.exe'
    if (-not (Test-Path $makensis)) { throw 'Extracted NSIS folder did not contain makensis.exe.' }
}

if (Test-Path $outFile) { Remove-Item $outFile -Force }

Push-Location $root
try {
    & $makensis `
        "/DSTAGE_DIR=$stage" `
        "/DOUT_FILE=$outFile" `
        "/DICON_FILE=$icon" `
        "/DAPP_VERSION=$version" `
        "/DAPP_FILE_VERSION=$fileVersion" `
        $script
    if ($LASTEXITCODE -ne 0) { throw "makensis failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

$item = Get-Item $outFile
Write-Host ("Built {0} ({1:N0} bytes)" -f $item.FullName, $item.Length)
