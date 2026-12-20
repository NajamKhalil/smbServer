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
    $grant.Name = 'Photos <script>'
    $grant.Root = $shared
    $server = New-Object WebFolderServer
    $server.Update([BrowserGrant[]]@($grant))
    $server.Start($port)
    Assert ((Request '/' 'GET' $false).Status -eq 401) 'Anonymous requests must require sign-in.'
    $validAccount = $account
    try {
        $account += 'Missing'
        Assert ((Request '/').Status -eq 401) 'Invalid credentials were accepted.'
    } finally { $account = $validAccount }
    $index = Request '/'
    Assert ($index.Status -eq 200 -and $index.Body.Contains('Photos &lt;script&gt;')) 'Missing share on home page.'
    Assert ($index.Body.Contains('/Photos%20%3Cscript%3E/')) 'Share URL was not encoded.'
    Assert ((Request '/' 'HEAD').Status -eq 200) 'Home page HEAD failed.'
    Assert ((Request '/incorrect/').Status -eq 404) 'Unknown share was accepted.'
    $listing = Request '/Photos%20%3Cscript%3E/'
    Assert ($listing.Status -eq 200) 'Folder listing failed.'
    Assert ($listing.Body.Contains('Photos &lt;script&gt;')) 'Share title was not HTML escaped.'
    Assert ($listing.Body.Contains('hello &amp; world.txt')) 'Filename was not HTML escaped.'
    Assert (-not $listing.Body.Contains('junction')) 'Junction was listed.'
    Assert ($listing.Headers['Referrer-Policy'] -eq 'no-referrer') 'Referrer policy missing.'
    $download = Request '/Photos%20%3Cscript%3E/hello%20%26%20world.txt'
    Assert ($download.Status -eq 200 -and $download.Body -eq 'download content') 'Download content mismatch.'
    Assert ($download.Headers['Content-Disposition'].StartsWith('attachment;')) 'Files must download as attachments.'
    Assert ((Request '/Photos%20%3Cscript%3E/folder/nested.txt').Body -eq 'nested content') 'Nested download failed.'
    Assert ((Request '/Photos%20%3Cscript%3E/folder/').Status -eq 200) 'Nested folder listing failed.'
    Assert ((Request '/Photos%20%3Cscript%3E/missing.txt').Status -eq 404) 'Missing file must return 404.'
    Assert ((Request '/Photos%20%3Cscript%3E/folder%2fnested.txt').Status -eq 403) 'Encoded separator was accepted.'
    Assert ((Request '/Photos%20%3Cscript%3E/' 'POST').Status -eq 405) 'Write method was accepted.'
    $head = Request '/Photos%20%3Cscript%3E/hello%20%26%20world.txt' 'HEAD'
    Assert ($head.Status -eq 200 -and $head.Body.Length -eq 0) 'HEAD must not send a body.'
    $denied = Join-Path $shared 'denied.txt'
    [IO.File]::WriteAllText($denied, 'private')
    $acl = Get-Acl -LiteralPath $denied
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        $user.SID, 'Read', 'Deny')))
    Set-Acl -LiteralPath $denied -AclObject $acl
    Assert ((Request '/Photos%20%3Cscript%3E/denied.txt').Status -eq 403) 'Browser bypassed NTFS permissions.'
    Assert ((Request '/Photos%20%3Cscript%3E/').Status -eq 200) 'An inaccessible file broke the folder listing.'
    $server.Update([BrowserGrant[]]@())
    Assert ((Request '/Photos%20%3Cscript%3E/').Status -eq 404) 'Disabled share still works.'
    Assert (-not (Request '/').Body.Contains('Photos')) 'Disabled share still listed.'
    Write-Output 'PASS: SMB username/password and read-only access; HTTPS sign-in, account/NTFS enforcement, downloads, path checks, and revocation.'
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

