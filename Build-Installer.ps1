#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$version = '1.5.2'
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
    ('/win32manifest:' + (Join-Path $PSScriptRoot 'installer\app.manifest')),
    ('/out:' + $exe)
)
foreach ($file in @('SmbShareManager.ps1', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt')) {
    $path = Join-Path $PSScriptRoot $file
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing payload: $path" }
    $arguments += "/resource:$path,Payload.$file"
}
$arguments += Join-Path $PSScriptRoot 'installer\SetupLauncher.cs'
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { throw "Installer compilation failed: $LASTEXITCODE" }
$hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $([IO.Path]::GetFileName($exe))" | Set-Content -LiteralPath (Join-Path $output 'SHA256SUMS.txt') -Encoding ASCII
Write-Output "Built: $exe"
