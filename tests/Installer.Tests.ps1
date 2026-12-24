#Requires -Version 5.1
# SMB Share Manager | Installer.Tests.ps1
# Author: Najam Khalil
# Verify installer version, embedded files, and checksum.

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$exe = Join-Path $root 'dist\SMB-Share-Manager-Setup-1.16.0.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Run Build-Installer.ps1 first.' }
# Inspect the assembly without executing its elevated entry point.
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
if ($assembly.GetName().Version.ToString() -ne '1.16.0.0') { throw 'Incorrect assembly version.' }
$files = @('SmbShareManager.ps1', 'SmbShareManager.ico', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'MediaIndex.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'NetworkSetup.ps1', 'Launcher.html', 'Launcher.js', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'OfficePreview.mjs', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt', 'ffmpeg.exe', 'FFMPEG-LICENSE.txt')
if ($assembly.GetManifestResourceNames().Count -ne $files.Count) { throw 'Unexpected payload resource count.' }
foreach ($file in $files) {
    $stream = $assembly.GetManifestResourceStream("Payload.$file")
    if (-not $stream) { throw "Missing resource: $file" }
    $source = if ($file -eq 'ffmpeg.exe') { Join-Path $root 'dist\ffmpeg\bin\ffmpeg.exe' } elseif ($file -eq 'FFMPEG-LICENSE.txt') { Join-Path $root 'dist\ffmpeg\FFMPEG-LICENSE.txt' } else { Join-Path $root $file }
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $actual = ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
        finally { $sha.Dispose() }
        $expected = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -cne $expected) { throw "Embedded payload differs from source: $file" }
    } finally { $stream.Dispose() }
}
$expectedHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
$checksum = Get-Content -LiteralPath (Join-Path $root 'dist\SHA256SUMS.txt') -Raw
if ($checksum.Trim() -cne "$expectedHash  $([IO.Path]::GetFileName($exe))") {
    throw 'Published checksum does not match the EXE.'
}
Write-Output 'PASS: executable assembly version, embedded payload bytes, and release checksum.'
