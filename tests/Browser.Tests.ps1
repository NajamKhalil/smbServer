#Requires -Version 5.1
# HTTP integration checks require administrator access for the HttpListener prefix.
$ErrorActionPreference = 'Stop'
Add-Type -Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'BrowserServer.cs')
$sandbox = Join-Path "$env:LOCALAPPDATA\Temp\opencode" ('SmbBrowser-Test-' + [guid]::NewGuid())
$server = $null
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Request([string]$Path, [string]$Method = 'GET') {
    $request = [Net.HttpWebRequest]::Create("http://localhost:$port$Path")
    $request.Method = $Method
    if ($Method -eq 'POST') { $request.ContentLength = 0 }
    $request.Proxy = $null
    $request.Timeout = 5000
    try { $response = $request.GetResponse() }
    catch [Net.WebException] {
        if (-not $_.Exception.Response) { throw }
        $response = $_.Exception.Response
    }
    $reader = New-Object IO.StreamReader($response.GetResponseStream())
    try {
        return @{
            Status = [int]$response.StatusCode
            Body = $reader.ReadToEnd()
            Headers = $response.Headers
        }
    } finally { $reader.Dispose(); $response.Dispose() }
}
try {
    $null = New-Item -ItemType Directory -Path $sandbox
    $folder = Join-Path $sandbox 'folder'
    $null = New-Item -ItemType Directory -Path $folder
    [IO.File]::WriteAllText((Join-Path $sandbox 'hello & world.txt'), 'download content')
    [IO.File]::WriteAllText((Join-Path $folder 'nested.txt'), 'nested content')
    foreach ($bad in @('..', '.', 'trailing.', 'space ', 'file:stream', 'a\b', 'a/b')) {
        $rejected = $false
        try { $null = [WebFolderServer]::Resolve($sandbox, [string[]]@($bad)) }
        catch { $rejected = $true }
        Assert $rejected "Path validation allowed $bad"
    }
    Assert ([WebFolderServer]::Resolve($sandbox, [string[]]@('folder', 'nested.txt')) -eq
        (Join-Path $folder 'nested.txt')) 'Valid nested path was rejected.'
    $link = Join-Path $sandbox 'junction'
    $null = New-Item -ItemType Junction -Path $link -Target $folder
    $rejected = $false
    try { $null = [WebFolderServer]::Resolve($sandbox, [string[]]@('junction', 'nested.txt')) }
    catch { $rejected = $true }
    Assert $rejected 'Junction traversal was allowed.'

    $probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    $grant = New-Object BrowserGrant
    $grant.Name = 'Photos <script>'
    $grant.Root = $sandbox
    $grant.Token = 'TestTokenOnly'
    $server = New-Object WebFolderServer
    $server.Update([BrowserGrant[]]@($grant))
    $server.Start($port)
    Assert ((Request '/').Status -eq 404) 'Root must not list shares.'
    Assert ((Request '/incorrect/').Status -eq 404) 'Unknown token was accepted.'
    $listing = Request '/TestTokenOnly/'
    Assert ($listing.Status -eq 200) 'Folder listing failed.'
    Assert ($listing.Body.Contains('Photos &lt;script&gt;')) 'Share title was not HTML escaped.'
    Assert ($listing.Body.Contains('hello &amp; world.txt')) 'Filename was not HTML escaped.'
    Assert (-not $listing.Body.Contains('junction')) 'Junction was listed.'
    Assert ($listing.Headers['Referrer-Policy'] -eq 'no-referrer') 'Referrer policy missing.'
    $download = Request '/TestTokenOnly/hello%20%26%20world.txt'
    Assert ($download.Status -eq 200 -and $download.Body -eq 'download content') 'Download content mismatch.'
    Assert ($download.Headers['Content-Disposition'].StartsWith('attachment;')) 'Files must download as attachments.'
    Assert ((Request '/TestTokenOnly/folder/nested.txt').Body -eq 'nested content') 'Nested download failed.'
    Assert ((Request '/TestTokenOnly/folder/').Status -eq 200) 'Nested folder listing failed.'
    Assert ((Request '/TestTokenOnly/missing.txt').Status -eq 404) 'Missing file must return 404.'
    Assert ((Request '/TestTokenOnly/folder%2fnested.txt').Status -eq 403) 'Encoded separator was accepted.'
    Assert ((Request '/TestTokenOnly/' 'POST').Status -eq 405) 'Write method was accepted.'
    $head = Request '/TestTokenOnly/hello%20%26%20world.txt' 'HEAD'
    Assert ($head.Status -eq 200 -and $head.Body.Length -eq 0) 'HEAD must not send a body.'
    $server.Update([BrowserGrant[]]@())
    Assert ((Request '/TestTokenOnly/').Status -eq 404) 'Revoked token still works.'
    Write-Output 'PASS: HTTP listings/downloads, escaping, read-only methods, path/junction rejection, HEAD, and revocation.'
} finally {
    if ($server) { $server.Dispose() }
    # Remove the junction itself before recursive test cleanup.
    if (Test-Path -LiteralPath (Join-Path $sandbox 'junction')) {
        [IO.Directory]::Delete((Join-Path $sandbox 'junction'))
    }
    if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force }
}
