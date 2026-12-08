<#
.SYNOPSIS
Install or update LAMWorkOrder on a USB-connected Android phone from a GitHub Release.
.DESCRIPTION
Run in Windows PowerShell 5.1 or PowerShell 7. Android Studio is not required.
The release must contain LAMWorkOrder.apk and SHA256SUMS.txt. The first release
must be published by the app owner before this installer can download anything.
.PARAMETER Serial
Choose a particular device when more than one phone is connected.
.PARAMETER DownloadOnly
Download and verify the APK without downloading ADB or changing a phone.
#>
param([string]$Serial, [switch]$DownloadOnly)

function Invoke-LamNative {
    param([string]$File, [string[]]$Arguments)
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = @(& $File @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    [pscustomobject]@{ Code = $code; Output = $output }
}

function Select-LamRelease {
    param([object[]]$Releases)
    $eligible = @($Releases | Where-Object {
        -not $_.draft -and -not $_.prerelease -and
        @($_.assets | Where-Object { $_.name -ceq 'LAMWorkOrder.apk' }).Count -eq 1 -and
        @($_.assets | Where-Object { $_.name -ceq 'SHA256SUMS.txt' }).Count -eq 1
    } | Sort-Object { [DateTimeOffset]::Parse($_.published_at) } -Descending)
    if ($eligible.Count -eq 0) {
        throw 'No Android release is available yet. Publish LAMWorkOrder.apk and SHA256SUMS.txt together at https://github.com/brutus1214/LAMWorkOrder/releases . No phone changes were made.'
    }
    $eligible[0]
}

function Assert-LamChecksum {
    param([string]$Apk, [string]$Checksums)
    $lines = @(Get-Content -LiteralPath $Checksums | Where-Object {
        $_ -cmatch '^[a-fA-F0-9]{64}\s+\*?LAMWorkOrder\.apk\s*$'
    })
    if ($lines.Count -ne 1) { throw 'The release needs exactly one SHA-256 checksum for LAMWorkOrder.apk. Nothing was installed.' }
    $expected = $lines[0].Substring(0, 64)
    if ((Get-FileHash -LiteralPath $Apk -Algorithm SHA256).Hash -ine $expected) {
        throw 'APK checksum mismatch. The download was not used and nothing was installed. Try again or contact the app owner.'
    }
}

function Get-LamVerifiedApk {
    param([string]$Directory)
    $headers = @{ 'User-Agent' = 'LAMWorkOrder-Setup'; 'Accept' = 'application/vnd.github+json' }
    $releases = Invoke-RestMethod -UseBasicParsing -Uri 'https://api.github.com/repos/brutus1214/LAMWorkOrder/releases?per_page=100' -Headers $headers -TimeoutSec 30
    $release = Select-LamRelease -Releases $releases
    Write-Host "Downloading LAMWorkOrder release $($release.tag_name)..."
    foreach ($name in @('SHA256SUMS.txt', 'LAMWorkOrder.apk')) {
        $asset = $release.assets | Where-Object { $_.name -ceq $name }
        $url = [Uri]$asset.browser_download_url
        if ($url.Scheme -ne 'https' -or $url.Host -ne 'github.com' -or $url.UserInfo -or
            -not $url.AbsolutePath.StartsWith('/brutus1214/LAMWorkOrder/releases/download/', [StringComparison]::Ordinal)) {
            throw 'The release contains an unexpected download address. Nothing was installed.'
        }
        Invoke-WebRequest -UseBasicParsing -Uri $url.AbsoluteUri -OutFile (Join-Path $Directory $name) -TimeoutSec 300
    }
    $apk = Join-Path $Directory 'LAMWorkOrder.apk'
    Assert-LamChecksum -Apk $apk -Checksums (Join-Path $Directory 'SHA256SUMS.txt')
    Write-Host 'APK checksum verified.' -ForegroundColor Green
    $apk
}

function Resolve-LamAdb {
    param([string]$InstallerDirectory)
    $candidates = @()
    $command = Get-Command adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { $candidates += $command.Source }
    foreach ($sdk in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, (Join-Path $env:LOCALAPPDATA 'Android\Sdk'), $InstallerDirectory)) {
        if ($sdk) { $candidates += Join-Path $sdk 'platform-tools\adb.exe' }
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    Write-Host 'Google Android SDK Platform-Tools (ADB) is required. Android Studio is not required.'
    Write-Host 'Download and SDK terms: https://developer.android.com/tools/releases/platform-tools'
    $answer = Read-Host 'Download Platform-Tools from Google into your LAMWorkOrder folder? [y/N]'
    if ($answer -notmatch '^(y|yes)$') { throw 'Cancelled. No phone changes were made.' }
    $zip = Join-Path $InstallerDirectory ('platform-tools-' + [Guid]::NewGuid().ToString('N') + '.zip')
    try {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip -TimeoutSec 300
        Expand-Archive -LiteralPath $zip -DestinationPath $InstallerDirectory -Force
    } finally {
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    }
    $adb = Join-Path $InstallerDirectory 'platform-tools\adb.exe'
    if (-not (Test-Path -LiteralPath $adb -PathType Leaf)) { throw 'Could not install Android Platform-Tools.' }
    $adb
}

function Get-LamPhone {
    param([string]$Adb, [string]$Serial)
    # -d selects a physical USB device and does not silently choose an emulator/Wi-Fi device.
    $selector = @('-d')
    if ($Serial) { $selector = @('-s', $Serial) }
    $state = Invoke-LamNative -File $Adb -Arguments ($selector + @('get-state'))
    if ($state.Code -ne 0 -or @($state.Output | Where-Object { $_.Trim() -ceq 'device' }).Count -ne 1) {
        throw "Cannot access one authorized phone. Unlock it, enable USB debugging, use a USB data cable, and tap Allow on the phone. If several phones are connected, disconnect the others or pass -Serial. Windows may also need the phone manufacturer's USB driver.`n$($state.Output -join "`n")"
    }
    $result = Invoke-LamNative -File $Adb -Arguments ($selector + @('get-serialno'))
    if ($result.Code -ne 0 -or $result.Output.Count -ne 1 -or $result.Output[0] -match '\s' -or $result.Output[0] -eq 'unknown') {
        throw 'Could not identify the connected phone. Reconnect it and try again.'
    }
    $result.Output[0]
}

function Install-LamApk {
    param([string]$Adb, [string]$Serial, [string]$Apk)
    $sdk = Invoke-LamNative -File $Adb -Arguments @('-s', $Serial, 'shell', 'getprop', 'ro.build.version.sdk')
    $level = 0
    if ($sdk.Code -ne 0 -or -not [int]::TryParse(($sdk.Output -join '').Trim(), [ref]$level)) {
        throw 'Could not check the Android version. Nothing was installed.'
    }
    if ($level -lt 26) { throw 'LAMWorkOrder requires Android 8.0 or newer. Nothing was installed.' }
    Write-Host "Installing on $Serial. Approve installation on the phone if asked..."
    # -r replaces a compatible installation while retaining its data. Never uninstall or downgrade.
    $result = Invoke-LamNative -File $Adb -Arguments @('-s', $Serial, 'install', '-r', $Apk)
    $message = $result.Output -join "`n"
    if ($result.Code -ne 0 -or $message -notmatch '(?m)^Success\s*$') {
        if ($message -match 'UPDATE_INCOMPATIBLE|INCONSISTENT_CERTIFICATES') {
            throw "Android rejected the update because its signing key differs from the installed app. Ask the app owner for an APK signed with the original key. The existing app was not removed.`n$message"
        }
        if ($message -match 'VERSION_DOWNGRADE') {
            throw "A newer app version is already installed. Ask for a release with a higher versionCode. The existing app was not removed.`n$message"
        }
        throw "Android did not confirm installation. The installer will not remove the existing app or clear its data.`n$message"
    }
    Write-Host 'LAMWorkOrder installed successfully.' -ForegroundColor Green
    $launch = Invoke-LamNative -File $Adb -Arguments @('-s', $Serial, 'shell', 'am', 'start', '-n', 'com.lamworkorder/.MainActivity')
    if ($launch.Code -ne 0 -or ($launch.Output -join ' ') -match 'Error') {
        Write-Host 'Open LAMWorkOrder from the phone home screen.'
    }
}

function Start-LamSetup {
    param([string]$Serial, [switch]$DownloadOnly)
    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') { throw 'Run this installer in PowerShell on your Windows PC.' }
    if ($PSVersionTable.PSVersion.Major -lt 5) { throw 'Windows PowerShell 5.1 or PowerShell 7 is required.' }
    $oldTls = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
        $root = Join-Path $env:LOCALAPPDATA 'LAMWorkOrder\installer'
        $download = Join-Path $root ('downloads\' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $download -Force | Out-Null
        # Stop here if a release is missing or damaged, before installing tools or touching a phone.
        $apk = Get-LamVerifiedApk -Directory $download
        if ($DownloadOnly) { Write-Host "Verified APK: $apk"; return }
        $adb = Resolve-LamAdb -InstallerDirectory $root
        Write-Host 'Connect and unlock the phone. Enable USB debugging and approve this PC on the phone.'
        $phone = Get-LamPhone -Adb $adb -Serial $Serial
        Install-LamApk -Adb $adb -Serial $phone -Apk $apk
    } finally { [Net.ServicePointManager]::SecurityProtocol = $oldTls }
}

# Dot-source to load the functions for tests; normal script/irm | iex execution runs setup.
if ($MyInvocation.InvocationName -ne '.') { Start-LamSetup @PSBoundParameters }
