<# Prepare an APK and its checksum for GitHub Releases. Does not upload or sign files. #>
param(
    [Parameter(Mandatory = $true)][string]$ApkPath,
    [string]$OutputDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\android-download')
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $ApkPath -PathType Leaf) -or [IO.Path]::GetExtension($ApkPath) -ine '.apk') {
    throw 'Select the signed APK created by Android Studio (not an .aab file).'
}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$destination = Join-Path $OutputDirectory 'LAMWorkOrder.apk'
$checksums = Join-Path $OutputDirectory 'SHA256SUMS.txt'
if (Test-Path -LiteralPath $destination) { throw 'The output APK already exists. Choose a new -OutputDirectory to avoid replacing an older release.' }
if (Test-Path -LiteralPath $checksums) { throw 'The checksum file already exists. Choose a new -OutputDirectory.' }
Copy-Item -LiteralPath $ApkPath -Destination $destination
$hash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($checksums, "$hash  LAMWorkOrder.apk`n", [Text.Encoding]::ASCII)
Write-Host 'Prepared these two files. Upload both to the same GitHub Release:'
Write-Host $destination
Write-Host $checksums
Write-Host 'This helper packages your chosen APK; it does not verify its signature, package name, or backend settings.'
Write-Host 'Test the signed APK on a phone before publishing it. Keep your signing key private and reuse it for updates.'
