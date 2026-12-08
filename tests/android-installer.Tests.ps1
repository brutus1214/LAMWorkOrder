# Offline behavior tests: no network, ADB, or connected phone is used.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
foreach ($file in @('setup.ps1', 'scripts/prepare-android-download.ps1', 'tests/android-installer.Tests.ps1')) {
    $tokens = $null
    $parseErrors = $null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $file), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors) { throw ($parseErrors | Out-String) }
}
. (Join-Path $repo 'setup.ps1')
function Assert-True($Condition, $Message) { if (-not $Condition) { throw $Message } }
function Assert-Throws([scriptblock]$Action, [string]$Expected) {
    try { & $Action } catch {
        if ($_.Exception.Message -notlike "*$Expected*") { throw "Unexpected error: $_" }
        return
    }
    throw "Expected failure containing: $Expected"
}
function New-TestRelease([string]$Tag, [string]$Date, [bool]$Prerelease = $false) {
    [pscustomobject]@{
        tag_name = $Tag; published_at = $Date; draft = $false; prerelease = $Prerelease
        assets = @(
            [pscustomobject]@{name = 'LAMWorkOrder.apk'; browser_download_url = "https://github.com/brutus1214/LAMWorkOrder/releases/download/$Tag/LAMWorkOrder.apk"},
            [pscustomobject]@{name = 'SHA256SUMS.txt'; browser_download_url = "https://github.com/brutus1214/LAMWorkOrder/releases/download/$Tag/SHA256SUMS.txt"}
        )
    }
}
$folder = Join-Path ([IO.Path]::GetTempPath()) ('lam-installer-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $folder | Out-Null
try {
    $apk = Join-Path $folder 'LAMWorkOrder.apk'
    $sums = Join-Path $folder 'SHA256SUMS.txt'
    [IO.File]::WriteAllText($apk, 'test fixture; not an APK')
    $digest = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash
    [IO.File]::WriteAllText($sums, "$digest  LAMWorkOrder.apk`n")
    Assert-LamChecksum $apk $sums
    [IO.File]::AppendAllText($apk, 'corruption')
    Assert-Throws { Assert-LamChecksum $apk $sums } 'checksum mismatch'
    [IO.File]::WriteAllText($sums, "$digest  Wrong.apk`n")
    Assert-Throws { Assert-LamChecksum $apk $sums } 'exactly one'
    [IO.File]::WriteAllText($sums, "$digest  LAMWorkOrder.apk`n$digest  LAMWorkOrder.apk`n")
    Assert-Throws { Assert-LamChecksum $apk $sums } 'exactly one'

    $old = New-TestRelease 'old' '2026-01-01T00:00:00Z'
    $current = New-TestRelease 'current' '2026-02-01T00:00:00Z'
    $preview = New-TestRelease 'preview' '2026-03-01T00:00:00Z' $true
    $other = New-TestRelease 'ios-only' '2026-04-01T00:00:00Z'
    $other.assets = @()
    $draft = New-TestRelease 'draft' '2026-05-01T00:00:00Z'
    $draft.draft = $true
    Assert-True ((Select-LamRelease @($old, $preview, $current, $other, $draft)).tag_name -eq 'current') 'Selected the wrong release'
    Assert-Throws { Select-LamRelease @($preview, $other, $draft) } 'No Android release'

    # Fake GitHub responses to exercise downloaded checksums, including URL rejection.
    $script:testReleases = @($current)
    $script:corruptDownload = $false
    function Invoke-RestMethod { param($Uri, $Headers, $TimeoutSec, [switch]$UseBasicParsing) $script:testReleases }
    function Invoke-WebRequest {
        param($Uri, $OutFile, $TimeoutSec, [switch]$UseBasicParsing)
        if ($Uri.EndsWith('SHA256SUMS.txt')) {
            [IO.File]::WriteAllText($OutFile, "$script:testDigest  LAMWorkOrder.apk`n")
        } else {
            $content = 'download fixture'
            if ($script:corruptDownload) { $content = 'damaged fixture' }
            [IO.File]::WriteAllText($OutFile, $content)
        }
    }
    [IO.File]::WriteAllText($apk, 'download fixture')
    $script:testDigest = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash
    Assert-True ((Get-LamVerifiedApk $folder) -eq $apk) 'Wrong downloaded path'
    $script:corruptDownload = $true
    Assert-Throws { Get-LamVerifiedApk $folder } 'checksum mismatch'
    $current.assets[1].browser_download_url = 'https://example.com/SHA256SUMS.txt'
    Assert-Throws { Get-LamVerifiedApk $folder } 'unexpected download address'

    $script:nativeCalls = New-Object 'System.Collections.Generic.List[object]'
    $script:installResult = [pscustomobject]@{Code = 0; Output = @('Success')}
    $script:phoneState = [pscustomobject]@{Code = 0; Output = @('device')}
    $script:sdkLevel = '35'
    function Invoke-LamNative {
        param([string]$File, [string[]]$Arguments)
        $script:nativeCalls.Add($Arguments)
        switch ($Arguments[-1]) {
            'get-state' { return $script:phoneState }
            'get-serialno' { return [pscustomobject]@{Code = 0; Output = @('phone-123')} }
            'ro.build.version.sdk' { return [pscustomobject]@{Code = 0; Output = @($script:sdkLevel)} }
        }
        if ($Arguments -contains 'install') { return $script:installResult }
        [pscustomobject]@{Code = 0; Output = @('Starting activity')}
    }
    Assert-True ((Get-LamPhone 'mock-adb') -eq 'phone-123') 'Wrong USB phone'
    Assert-True ($script:nativeCalls[0][0] -eq '-d') 'Default must select USB, not any emulator or Wi-Fi device'
    $script:nativeCalls.Clear()
    [void](Get-LamPhone 'mock-adb' 'selected-phone')
    Assert-True (($script:nativeCalls[0] -join ' ') -eq '-s selected-phone get-state') 'Explicit serial not used'
    $script:phoneState = [pscustomobject]@{Code = 1; Output = @('error: device unauthorized')}
    Assert-Throws { Get-LamPhone 'mock-adb' } 'authorized phone'
    $script:phoneState = [pscustomobject]@{Code = 1; Output = @('error: more than one device')}
    Assert-Throws { Get-LamPhone 'mock-adb' } 'authorized phone'

    $script:nativeCalls.Clear()
    Install-LamApk 'mock-adb' 'phone-123' $apk
    Assert-True (($script:nativeCalls[1][0..3] -join ' ') -eq '-s phone-123 install -r') 'Must install while retaining data'
    Assert-True ($script:nativeCalls[1].Count -eq 5) 'Unexpected install flags'
    Assert-True ($script:nativeCalls.Count -eq 3) 'Successful install should launch app'
    foreach ($failure in @('INSTALL_FAILED_UPDATE_INCOMPATIBLE', 'INSTALL_FAILED_VERSION_DOWNGRADE', 'INSTALL_FAILED_USER_RESTRICTED')) {
        $script:nativeCalls.Clear()
        $script:installResult = [pscustomobject]@{Code = 1; Output = @("Failure [$failure]")}
        Assert-Throws { Install-LamApk 'mock-adb' 'phone-123' $apk } $failure
        Assert-True ($script:nativeCalls.Count -eq 2) 'Failed install must not remove app, clear data, retry, or launch'
    }
    $script:nativeCalls.Clear()
    $script:sdkLevel = '25'
    Assert-Throws { Install-LamApk 'mock-adb' 'phone-123' $apk } 'Android 8.0'
    Assert-True ($script:nativeCalls.Count -eq 1) 'Must not install on an unsupported Android version'

    $prepared = Join-Path $folder 'prepared'
    & (Join-Path $repo 'scripts/prepare-android-download.ps1') -ApkPath $apk -OutputDirectory $prepared
    Assert-LamChecksum (Join-Path $prepared 'LAMWorkOrder.apk') (Join-Path $prepared 'SHA256SUMS.txt')
    Assert-Throws { & (Join-Path $repo 'scripts/prepare-android-download.ps1') -ApkPath $apk -OutputDirectory $prepared } 'already exists'
    Write-Host 'PASS: parsing, release selection, checksum verification, device selection, updates, failures, and packaging.' -ForegroundColor Green
} finally { Remove-Item -LiteralPath $folder -Recurse -Force }
