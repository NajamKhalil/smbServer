#Requires -Version 5.1
# Requires elevation. Creates and removes an isolated Windows account, certificate,
# HTTPS binding, SMB share and temporary files. Does not add firewall rules or trust certificates.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'BrowserAccess.ps1')
$sandbox = Join-Path $env:ProgramData ('SmbBrowser-Test-' + [guid]::NewGuid())
$shared = Join-Path $sandbox 'shared'
$server = $null
$user = $null
$certificate = $null
$testShare = $null
$testDrive = $null
$port = $null
$oldValidation = [Net.ServicePointManager]::ServerCertificateValidationCallback
$oldProtocol = [Net.ServicePointManager]::SecurityProtocol
Add-Type @'
using System.Net;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;
public static class TestCertificatePin {
    public static string Thumbprint;
    public static bool Validate(object sender, X509Certificate certificate, X509Chain chain, SslPolicyErrors errors) {
        return certificate != null && certificate.GetCertHashString() == Thumbprint;
    }
    public static void Install() { ServicePointManager.ServerCertificateValidationCallback = Validate; }
}
'@
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Request([string]$Path, [string]$Method = 'GET', [bool]$Authenticated = $true) {
    $request = [Net.HttpWebRequest]::Create("https://localhost:$port$Path")
    $request.Method = $Method
    if ($Method -eq 'POST') { $request.ContentLength = 0 }
    $request.Proxy = $null
    $request.Timeout = 5000
    if ($Authenticated) {
        $request.Headers['Authorization'] = 'Basic ' + [Convert]::ToBase64String(
            [Text.Encoding]::UTF8.GetBytes("${account}:$testPassword"))
    }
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
    $null = New-Item -ItemType Directory -Path $shared
    $folder = Join-Path $shared 'folder'
    $null = New-Item -ItemType Directory -Path $folder
    [IO.File]::WriteAllText((Join-Path $shared 'hello & world.txt'), 'download content')
    [IO.File]::WriteAllText((Join-Path $folder 'nested.txt'), 'nested content')
    foreach ($bad in @('..', '.', 'trailing.', 'space ', 'file:stream', 'a\b', 'a/b')) {
        $rejected = $false
        try { $null = [WebFolderServer]::Resolve($shared, [string[]]@($bad)) }
        catch { $rejected = $true }
        Assert $rejected "Path validation allowed $bad"
    }
    Assert ([WebFolderServer]::Resolve($shared, [string[]]@('folder', 'nested.txt')) -eq
        (Join-Path $folder 'nested.txt')) 'Valid nested path was rejected.'
    $link = Join-Path $shared 'junction'
    $null = New-Item -ItemType Junction -Path $link -Target $folder
    $rejected = $false
    try { $null = [WebFolderServer]::Resolve($shared, [string[]]@('junction', 'nested.txt')) }
    catch { $rejected = $true }
    Assert $rejected 'Junction traversal was allowed.'

    $probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $probe.Start()
    $port = $probe.LocalEndpoint.Port
    $probe.Stop()
    $script:WebPort = $port
    $script:WebConfigDirectory = Join-Path $sandbox 'config'
    $script:WebTlsState = Join-Path $script:WebConfigDirectory 'https.json'
    $certificate = Initialize-BrowserTls
    [TestCertificatePin]::Thumbprint = $certificate.Thumbprint
    [TestCertificatePin]::Install()
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $testPassword = 'Test!9a-' + [char]0x00E9 + [guid]::NewGuid().ToString('N')
    $secret = ConvertTo-SecureString $testPassword -AsPlainText -Force
    try {
        $user = New-LocalUser -Name ('SMBTest' + [guid]::NewGuid().ToString('N').Substring(0, 10)) -Password $secret
        Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
    } finally { $secret.Dispose() }
    $account = "$env:COMPUTERNAME\$($user.Name)"
    $identity = [WindowsSignIn]::Authenticate($account, $testPassword)
    try { Assert ($identity.User.Value -eq $user.SID.Value) 'Windows credential validation failed.' }
    finally { $identity.Dispose() }
    $acl = Get-Acl -LiteralPath $shared
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        $user.SID, 'ReadAndExecute', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    Set-Acl -LiteralPath $shared -AclObject $acl
    $testShare = New-SmbShare -Name ('SMBTest-' + [guid]::NewGuid().ToString('N')) `
        -Path $shared -ReadAccess $account -EncryptData $true
    $secret = ConvertTo-SecureString $testPassword -AsPlainText -Force
    try {
        $credential = New-Object Management.Automation.PSCredential($account, $secret)
        $testDrive = New-PSDrive -Name 'SMBTestDrive' -PSProvider FileSystem `
            -Root "\\127.0.0.1\$($testShare.Name)" -Credential $credential -Scope Script
        Assert ((Get-Content -LiteralPath 'SMBTestDrive:\hello & world.txt' -Raw) -eq 'download content') 'SMB credential access failed.'
        $writeBlocked = $false
        try { Set-Content -LiteralPath 'SMBTestDrive:\write-test.txt' -Value 'blocked' -ErrorAction Stop }
        catch { $writeBlocked = $true }
        Assert $writeBlocked 'Read-only SMB access permitted a write.'
    } finally { $secret.Dispose() }
    $grant = New-Object BrowserGrant
    $grant.Name = $testShare.Name
    $grant.Root = $shared
    $shareUrl = '/' + [Uri]::EscapeDataString($grant.Name) + '/'
    $server = New-Object WebFolderServer
    $server.LoadAssets((Split-Path $PSScriptRoot -Parent))
    $server.Update([BrowserGrant[]]@($grant))
    $server.Start($port)
    Assert ((Request '/' 'GET' $false).Status -eq 401) 'Anonymous requests must require sign-in.'
    $validAccount = $account
    try {
        $account += 'Missing'
        Assert ((Request '/').Status -eq 401) 'Invalid credentials were accepted.'
    } finally { $account = $validAccount }
    $index = Request '/?list=1'
    Assert ($index.Status -eq 200 -and $index.Body.Contains($grant.Name)) 'Missing share on home page.'
    Assert ((($index.Body | ConvertFrom-Json).entries[0].url) -eq $shareUrl) 'Share URL was not encoded.'
    Assert ((Request '/?asset=PdfRenderer.mjs').Headers['Content-Type'].StartsWith('text/javascript')) 'PDF renderer missing.'
    Assert ((Request '/?asset=PdfWorker.mjs').Status -eq 200) 'PDF worker missing.'
    Assert ((Request '/' 'HEAD').Status -eq 200) 'Home page HEAD failed.'
    Assert ((Request '/incorrect/').Status -eq 404) 'Unknown share was accepted.'
    $listing = Request ($shareUrl + '?list=1')
    Assert ($listing.Status -eq 200) 'Folder listing failed.'
    Assert (($listing.Body | ConvertFrom-Json).name -eq $grant.Name) 'Share title missing.'
    Assert ('hello & world.txt' -in ($listing.Body | ConvertFrom-Json).entries.name) 'Filename missing.'
    Assert (-not $listing.Body.Contains('junction')) 'Junction was listed.'
    Assert ($listing.Headers['Referrer-Policy'] -eq 'no-referrer') 'Referrer policy missing.'
    $download = Request ($shareUrl + 'hello%20%26%20world.txt')
    Assert ($download.Status -eq 200 -and $download.Body -eq 'download content') 'Download content mismatch.'
    Assert ($download.Headers['Content-Disposition'].StartsWith('attachment;')) 'Files must download as attachments.'
    $preview = Request ($shareUrl + 'hello%20%26%20world.txt?preview=1')
    Assert ($preview.Status -eq 200 -and $preview.Body -eq 'download content') 'TXT preview failed.'
    Assert ($preview.Headers['Content-Disposition'].StartsWith('attachment;')) 'Raw shared content must stay an attachment.'
    Assert ((Request ($shareUrl + 'hello%20%26%20world.txt?preview=1') 'GET' $false).Status -eq 401) 'Anonymous preview allowed.'
    [IO.File]::WriteAllText((Join-Path $shared 'active.html'), '<script>alert(1)</script>')
    Assert ((Request ($shareUrl + 'active.html?preview=1')).Status -eq 415) 'Active file preview allowed.'
    $large = [IO.File]::Create((Join-Path $shared 'large.txt'))
    try { $large.SetLength(2MB + 1) } finally { $large.Dispose() }
    Assert ((Request ($shareUrl + 'large.txt?preview=1')).Status -eq 413) 'Text preview limit ignored.'
    foreach ($extension in @('png','pdf')) {
        [IO.File]::WriteAllText((Join-Path $shared "sample.$extension"), 'fixture bytes')
        Assert ((Request ($shareUrl + "sample.$extension`?preview=1")).Status -eq 200) "$extension preview request failed."
    }
    Assert ((Request ($shareUrl + 'folder/nested.txt')).Body -eq 'nested content') 'Nested download failed.'
    Assert ((Request ($shareUrl + 'folder/')).Status -eq 200) 'Nested folder listing failed.'
    Assert ((Request ($shareUrl + 'missing.txt?preview=1')).Status -eq 404) 'Missing preview must return 404.'
    Assert ((Request ($shareUrl + 'folder%2fnested.txt?preview=1')).Status -eq 403) 'Encoded separator was accepted.'
    Assert ((Request $shareUrl 'POST').Status -eq 403) 'Unprotected write method was accepted.'
    $head = Request ($shareUrl + 'hello%20%26%20world.txt?preview=1') 'HEAD'
    Assert ($head.Status -eq 200 -and $head.Body.Length -eq 0) 'HEAD must not send a body.'
    $denied = Join-Path $shared 'denied.txt'
    [IO.File]::WriteAllText($denied, 'private')
    $acl = Get-Acl -LiteralPath $denied
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        $user.SID, 'Read', 'Deny')))
    Set-Acl -LiteralPath $denied -AclObject $acl
    Assert ((Request ($shareUrl + 'denied.txt?preview=1')).Status -eq 403) 'Preview bypassed NTFS permissions.'
    Assert ((Request $shareUrl).Status -eq 200) 'An inaccessible file broke the folder listing.'
    Block-SmbShareAccess -Name $testShare.Name -AccountName $account -Force | Out-Null
    Assert ((Request ($shareUrl + 'hello%20%26%20world.txt?preview=1')).Status -eq 403) 'Preview bypassed SMB deny.'
    Unblock-SmbShareAccess -Name $testShare.Name -AccountName $account -Force | Out-Null
    $server.Update([BrowserGrant[]]@())
    Assert ((Request ($shareUrl + 'hello%20%26%20world.txt?preview=1')).Status -eq 404) 'Disabled share preview still works.'
    Assert (@(((Request '/?list=1').Body | ConvertFrom-Json).entries).Count -eq 0) 'Disabled share still listed.'
    Write-Output 'PASS: HTTPS previews/downloads, PDF assets, preview limits, sign-in, SMB/NTFS deny enforcement, path checks, and revocation.'
} finally {
    if ($server) { $server.Dispose() }
    if ($testDrive) { Remove-PSDrive -Name $testDrive.Name -Force }
    if ($testShare) { Remove-SmbShare -Name $testShare.Name -Force }
    [Net.ServicePointManager]::ServerCertificateValidationCallback = $oldValidation
    [Net.ServicePointManager]::SecurityProtocol = $oldProtocol
    if ($certificate) {
        $null = & "$env:SystemRoot\System32\netsh.exe" http delete sslcert "ipport=0.0.0.0:$port" 2>&1
        Remove-Item -LiteralPath $certificate.PSPath -DeleteKey -Force
    }
    if ($user) { Remove-LocalUser -SID $user.SID }
    # Remove the junction itself before recursive test cleanup.
    if (Test-Path -LiteralPath (Join-Path $shared 'junction')) {
        [IO.Directory]::Delete((Join-Path $shared 'junction'))
    }
    if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force }
}

