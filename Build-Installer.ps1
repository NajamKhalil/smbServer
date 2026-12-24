#Requires -Version 5.1
# SMB Share Manager | Build-Installer.ps1
# Author: Najam Khalil
# Build the Windows installer and generate its checksum.

[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$version = '1.16.0'
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $compiler)) { throw 'The Windows .NET Framework C# compiler is required.' }
$output = Join-Path $PSScriptRoot 'dist'
$null = New-Item -ItemType Directory -Path $output -Force
$exe = Join-Path $output "SMB-Share-Manager-Setup-$version.exe"
$arguments = @(
    '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+',
    '/reference:System.Windows.Forms.dll',
    ('/win32icon:' + (Join-Path $PSScriptRoot 'SmbShareManager.ico')),
    ('/win32manifest:' + (Join-Path $PSScriptRoot 'installer\app.manifest')),
    ('/out:' + $exe)
)
# Video conversion uses a bundled FFmpeg build so users install nothing extra.
# The download is pinned and verified; the binary stays out of the repository.
$ffmpegUrl = 'https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-12-21-12-44/ffmpeg-n8.1.4-43-gfc652537fd-win64-lgpl-8.1.zip'
$ffmpegSha256 = 'b98f12e741dfbf29efaa58d9501a1be39bb695d64000d52c7831ed79de238005'
$ffmpegDir = Join-Path $output 'ffmpeg'
$ffmpeg = Join-Path $ffmpegDir 'bin\ffmpeg.exe'
$ffmpegLicense = Join-Path $ffmpegDir 'FFMPEG-LICENSE.txt'
if (-not (Test-Path -LiteralPath $ffmpeg) -or -not (Test-Path -LiteralPath $ffmpegLicense)) {
    $null = New-Item -ItemType Directory -Path $ffmpegDir -Force
    $zip = Join-Path $ffmpegDir 'ffmpeg-lgpl.zip'
    if (-not (Test-Path -LiteralPath $zip) -or
        (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ne $ffmpegSha256) {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $ffmpegUrl -OutFile $zip -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $ffmpegSha256) { throw "FFmpeg download checksum mismatch: $hash" }
    $extract = Join-Path $ffmpegDir 'extract'
    if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force }
    Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
    $binary = Get-ChildItem -LiteralPath $extract -Recurse -Filter ffmpeg.exe | Select-Object -First 1
    if (-not $binary) { throw 'FFmpeg archive did not contain ffmpeg.exe.' }
    $null = New-Item -ItemType Directory -Path (Split-Path $ffmpeg) -Force
    Copy-Item -LiteralPath $binary.FullName -Destination $ffmpeg -Force
    $license = Get-ChildItem -LiteralPath $extract -Recurse -Filter LICENSE.txt | Select-Object -First 1
    if (-not $license) { throw 'FFmpeg archive did not contain its license file.' }
    Copy-Item -LiteralPath $license.FullName -Destination $ffmpegLicense -Force
    Remove-Item -LiteralPath $extract -Recurse -Force
}
$sources = @{ 'ffmpeg.exe' = $ffmpeg; 'FFMPEG-LICENSE.txt' = $ffmpegLicense }
foreach ($file in @('SmbShareManager.ps1', 'SmbShareManager.ico', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'MediaIndex.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'NetworkSetup.ps1', 'Launcher.html', 'Launcher.js', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'OfficePreview.mjs', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt', 'ffmpeg.exe', 'FFMPEG-LICENSE.txt')) {
    $path = if ($sources.ContainsKey($file)) { $sources[$file] } else { Join-Path $PSScriptRoot $file }
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing payload: $path" }
    $arguments += "/resource:$path,Payload.$file"
}
$arguments += Join-Path $PSScriptRoot 'installer\SetupLauncher.cs'
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { throw "Installer compilation failed: $LASTEXITCODE" }
$hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $([IO.Path]::GetFileName($exe))" | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ASCII
Write-Output "Built: $exe"
