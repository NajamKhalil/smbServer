#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$exe = Join-Path $root 'dist\SMB-Share-Manager-Setup-1.5.2.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Run Build-Installer.ps1 first.' }
# Inspect the assembly without executing its elevated entry point.
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
if ($assembly.GetName().Version.ToString() -ne '1.5.2.0') { throw 'Incorrect assembly version.' }
$files = @('SmbShareManager.ps1', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt')
if ($assembly.GetManifestResourceNames().Count -ne $files.Count) { throw 'Unexpected payload resource count.' }
foreach ($file in $files) {
    $stream = $assembly.GetManifestResourceStream("Payload.$file")
    if (-not $stream) { throw "Missing resource: $file" }
    $buffer = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($buffer)
        $expected = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root $file)))
        if ([Convert]::ToBase64String($buffer.ToArray()) -cne $expected) {
            throw "Embedded payload differs from source: $file"
        }
    } finally { $stream.Dispose(); $buffer.Dispose() }
}
$expectedHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
$checksum = Get-Content -LiteralPath (Join-Path $root 'dist\SHA256SUMS.txt') -Raw
if ($checksum.Trim() -cne "$expectedHash  $([IO.Path]::GetFileName($exe))") {
    throw 'Published checksum does not match the EXE.'
}
Write-Output 'PASS: executable assembly version, embedded payload bytes, and release checksum.'
