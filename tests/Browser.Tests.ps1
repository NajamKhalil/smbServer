#Requires -Version 5.1
# SMB Share Manager | Browser.Tests.ps1
# Author: Najam Khalil
# Test authenticated browser access against an isolated SMB share.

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
function MediaRequest([string]$Path, [string]$Range = $null, [string]$Method = 'GET') {
    Add-Type -AssemblyName System.Net.Http
    $client = New-Object Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds(60)
    try {
        $message = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($Method), "https://localhost:$port$Path")
        $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${account}:$testPassword"))
        $message.Headers.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new('Basic', $token)
        if ($Range) { $null = $message.Headers.TryAddWithoutValidation('Range', $Range) }
        $response = $client.SendAsync($message).GetAwaiter().GetResult()
        $headers = @{}
        foreach ($header in $response.Headers) { $headers[$header.Key] = ($header.Value -join ', ') }
        foreach ($header in $response.Content.Headers) { $headers[$header.Key] = ($header.Value -join ', ') }
        $body = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        return @{ Status = [int]$response.StatusCode; Body = $body; Headers = $headers }
    } finally { $client.Dispose() }
}
function Request([string]$Path, [string]$Method = 'GET', [bool]$Authenticated = $true, [string]$Library = '', [switch]$AudioOnly) {
    $request = [Net.HttpWebRequest]::Create("https://localhost:$port$Path")
    $request.Method = $Method
    if ($Method -eq 'POST') { $request.ContentLength = 0 }
    $request.Proxy = $null
    $request.Timeout = 5000
    if ($Library) { $request.Headers['X-Library'] = $Library }
    if ($AudioOnly) { $request.Headers['X-Library-Type'] = 'audio' }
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
    Assert ($server.OpenMediaIndex($script:WebConfigDirectory)) 'SQLite media index did not open.'
    $server.LoadAssets((Split-Path $PSScriptRoot -Parent))
    $server.Update([BrowserGrant[]]@($grant))
    $server.Start($port)
    Assert ((Request '/' 'GET' $false).Status -eq 401) 'Anonymous requests must require sign-in.'
    $validAccount = $account
    try {
        $account += 'Missing'
        Assert ((Request '/').Status -eq 401) 'Invalid credentials were accepted.'
    } finally { $account = $validAccount }
    $launcher = Request '/'
    foreach ($app in @('/Mydrive', '/MyPhotos', '/MyTube', '/MyMusic')) {
        Assert ($launcher.Body.Contains('href="' + $app + '"')) "Launcher missing $app."
        Assert ((Request $app).Status -eq 200) "App route failed: $app"
    }
    Assert ((Request '/Mydrive').Body.Contains('WebApp.js')) 'Drive did not load the file browser.'
    Assert ((Request '/MyPhotos').Body.Contains('WebApp.js')) 'MyPhotos did not load the gallery.'
    Assert ((Request '/MyTube').Body.Contains('WebApp.js')) 'MyTube did not load the video library.'
    Assert ((Request '/MyMusic').Body.Contains('WebApp.js')) 'MyMusic did not load the audio library.'
    Assert ((Request '/?asset=Launcher.js').Status -eq 200) 'Launcher script missing.'
    Assert ((Request '/?list=1').Body.Contains($grant.Name)) 'Legacy share list unavailable.'
    $index = Request '/Mydrive?list=1'
    Assert ($index.Status -eq 200 -and $index.Body.Contains($grant.Name)) 'Missing share on home page.'
    Assert ((($index.Body | ConvertFrom-Json).entries[0].url) -eq $shareUrl) 'Share URL was not encoded.'
    Assert ((Request '/?asset=PdfRenderer.mjs').Headers['Content-Type'].StartsWith('text/javascript')) 'PDF renderer missing.'
    Assert ((Request '/?asset=OfficePreview.mjs').Headers['Content-Type'].StartsWith('text/javascript')) 'Office viewer missing.'
    Assert ((Request '/?asset=PdfWorker.mjs').Status -eq 200) 'PDF worker missing.'
    Assert ((Request '/' 'HEAD').Status -eq 200) 'Home page HEAD failed.'
    Assert ((Request '/incorrect/').Status -eq 404) 'Unknown share was accepted.'
    $listing = Request ($shareUrl + '?list=1')
    Assert ($listing.Status -eq 200) 'Folder listing failed.'
    Assert (($listing.Body | ConvertFrom-Json).name -eq $grant.Name) 'Share title missing.'
    Assert ('hello & world.txt' -in ($listing.Body | ConvertFrom-Json).entries.name) 'Filename missing.'
    Assert (-not $listing.Body.Contains('junction')) 'Junction was listed.'
    # Only request the root summary. No client should have to walk subfolders.
    for ($attempt = 0; $attempt -lt 50; $attempt++) {
        $progress = ((Request '/?list=1&summary=1' -Library 'read').Body | ConvertFrom-Json).entries[0]
        if (-not $progress.scanning -and $progress.scan.done -ge 2) { break }
        Start-Sleep -Milliseconds 200
    }
    Assert ($progress.scan.done -ge 2 -and -not $progress.scanning) 'Account background scan did not finish.'
    $initial = (Request ($shareUrl + '?list=1') -Library 'read').Body | ConvertFrom-Json
    Assert $initial.reused 'Opening the app repeated the background scan.'
    Assert ('hello & world.txt' -notin $initial.entries.name) 'Unrelated documents entered the media index.'
    Assert ((Request ($shareUrl + '?list=1') -Library $initial.version).Status -eq 204) 'Unchanged folder was not reused.'
    Set-Content -LiteralPath (Join-Path $shared 'new-photo.jpg') -Value 'fixture'
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        $updated = Request ($shareUrl + '?list=1') -Library $initial.version
        if ($updated.Status -eq 200) { break }
        Start-Sleep -Milliseconds 100
    }
    Assert ($updated.Body.Contains('new-photo.jpg')) 'Folder update was missed.'
    Set-Content -LiteralPath (Join-Path $shared 'track.FLAC') -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $shared 'movie.mov') -Value 'fixture'
    $photos = (Request ($shareUrl + '?list=1') -Library 'refresh').Body | ConvertFrom-Json
    $songs = (Request ($shareUrl + '?list=1') -Library 'read' -AudioOnly).Body | ConvertFrom-Json
    Assert ('track.FLAC' -notin $photos.entries.name -and 'movie.mov' -in $photos.entries.name) 'Visual index contains audio.'
    Assert ('track.FLAC' -in $songs.entries.name -and 'folder' -in $songs.entries.name) 'MyMusic missed audio or subfolders.'
    Assert (@($songs.entries | Where-Object { -not $_.directory -and $_.name -ne 'track.FLAC' }).Count -eq 0) 'MyMusic listed non-audio files.'
    Assert ($listing.Headers['Referrer-Policy'] -eq 'no-referrer') 'Referrer policy missing.'
    $download = Request ($shareUrl + 'hello%20%26%20world.txt')
    Assert ($download.Status -eq 200 -and $download.Body -eq 'download content') 'Download content mismatch.'
    Assert ($download.Headers['Content-Disposition'].StartsWith('attachment;')) 'Files must download as attachments.'
    $null = New-Item -ItemType Directory -Path (Join-Path $folder 'empty')
    [IO.File]::WriteAllText((Join-Path $folder '.smb-upload-test'), 'unfinished')
    $archive = MediaRequest ($shareUrl + '?zip=1')
    Assert ($archive.Status -eq 200 -and $archive.Headers['Content-Type'] -eq 'application/zip') 'ZIP download failed.'
    Assert ($archive.Headers['Content-Disposition'].Contains($grant.Name + '.zip')) 'Share ZIP name missing.'
    $zip = [IO.Compression.ZipArchive]::new([IO.MemoryStream]::new($archive.Body))
    try {
        Assert ($zip.GetEntry('folder/empty/')) 'Empty folder missing from ZIP.'
        Assert ($zip.GetEntry('hello & world.txt')) 'Root file missing from ZIP.'
        Assert (-not ($zip.Entries.FullName -match 'junction|smb-upload')) 'ZIP included a junction or partial upload.'
        $reader = [IO.StreamReader]::new($zip.GetEntry('folder/nested.txt').Open())
        try { Assert ($reader.ReadToEnd() -eq 'nested content') 'Nested ZIP content mismatch.' }
        finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    $emptyZip = MediaRequest ($shareUrl + 'folder/empty/?zip=1')
    $zip = [IO.Compression.ZipArchive]::new([IO.MemoryStream]::new($emptyZip.Body))
    try { Assert ($zip.Entries.Count -eq 0) 'Expected a valid empty ZIP.' }
    finally { $zip.Dispose() }
    $preview = Request ($shareUrl + 'hello%20%26%20world.txt?preview=1')
    Assert ($preview.Status -eq 200 -and $preview.Body -eq 'download content') 'TXT preview failed.'
    Assert ($preview.Headers['Content-Disposition'].StartsWith('attachment;')) 'Raw shared content must stay an attachment.'
    Assert ((Request ($shareUrl + 'hello%20%26%20world.txt?preview=1') 'GET' $false).Status -eq 401) 'Anonymous preview allowed.'
    [IO.File]::WriteAllText((Join-Path $shared 'active.html'), '<script>alert(1)</script>')
    Assert ((Request ($shareUrl + 'active.html?preview=1')).Status -eq 415) 'Active file preview allowed.'
    $large = [IO.File]::Create((Join-Path $shared 'large.txt'))
    try { $large.SetLength(2MB + 1) } finally { $large.Dispose() }
    Assert ((Request ($shareUrl + 'large.txt?preview=1')).Status -eq 413) 'Text preview limit ignored.'
    foreach ($extension in @('png','pdf','docx','pptx','xlsx')) {
        [IO.File]::WriteAllText((Join-Path $shared "sample.$extension"), 'fixture bytes')
        Assert ((Request ($shareUrl + "sample.$extension`?preview=1")).Status -eq 200) "$extension preview request failed."
    }
    Assert ((Request ($shareUrl + 'folder/nested.txt')).Body -eq 'nested content') 'Nested download failed.'
    Assert ((Request ($shareUrl + 'folder/')).Status -eq 200) 'Nested folder listing failed.'
    Assert ((Request ($shareUrl + 'missing.txt?preview=1')).Status -eq 404) 'Missing preview must return 404.'
    Assert ((Request ($shareUrl + 'folder%2fnested.txt?preview=1')).Status -eq 403) 'Encoded separator was accepted.'
    [IO.File]::WriteAllBytes((Join-Path $shared 'clip.mp4'), [byte[]](1..64))
    $fullMedia = MediaRequest ($shareUrl + 'clip.mp4?media=1')
    Assert ($fullMedia.Status -eq 200 -and $fullMedia.Body.Length -eq 64 -and $fullMedia.Headers['Accept-Ranges'] -eq 'bytes') 'Media full response failed.'
    Assert ($fullMedia.Headers['Content-Type'] -eq 'video/mp4') 'Media content type wrong.'
    Assert ((Request ($shareUrl + 'clip.mp4?media=1') 'GET' $false).Status -eq 401) 'Anonymous media request allowed.'
    $partMedia = MediaRequest ($shareUrl + 'clip.mp4?media=1') 'bytes=10-19'
    Assert ($partMedia.Status -eq 206 -and $partMedia.Body.Length -eq 10 -and $partMedia.Headers['Content-Range'] -eq 'bytes 10-19/64') 'Media range response failed.'
    Assert ($partMedia.Body[0] -eq 11) 'Media range bytes wrong.'
    $suffixMedia = MediaRequest ($shareUrl + 'clip.mp4?media=1') 'bytes=-4'
    Assert ($suffixMedia.Status -eq 206 -and $suffixMedia.Body[0] -eq 61) 'Media suffix range wrong.'
    Assert ((MediaRequest ($shareUrl + 'clip.mp4?media=1') 'bytes=100-').Status -eq 416) 'Invalid range must return 416.'
    $headMedia = MediaRequest ($shareUrl + 'clip.mp4?media=1') $null 'HEAD'
    Assert ($headMedia.Status -eq 200 -and $headMedia.Body.Length -eq 0) 'Media HEAD failed.'
    Assert ((MediaRequest ($shareUrl + 'clip.mp4?media=converted')).Status -eq 409) 'Unprepared conversion must return 409.'
    $ffmpeg = Join-Path (Split-Path $PSScriptRoot -Parent) 'dist\ffmpeg\bin\ffmpeg.exe'
    if (Test-Path -LiteralPath $ffmpeg) {
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc=size=64x48:rate=10:duration=1' `
            -f lavfi -i 'sine=frequency=440:duration=1' -c:v libopenh264 -b:v 40k -pix_fmt yuv420p `
            -c:a aac -b:a 16k -shortest (Join-Path $shared 'remux.mkv')
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc=size=64x48:rate=10:duration=1' `
            -f lavfi -i 'sine=frequency=440:duration=1' -c:v mpeg4 -q:v 8 -c:a libmp3lame -b:a 32k `
            -shortest (Join-Path $shared 'legacy.avi')
        Assert ($LASTEXITCODE -eq 0) 'FFmpeg fixture generation failed.'
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'sine=frequency=440:duration=1' `
            -c:a wmav2 (Join-Path $shared 'voice.wma')
        Assert ($LASTEXITCODE -eq 0) 'Audio fixture generation failed.'
        $hiddenVideo = Join-Path $shared 'hidden.mkv'
        Copy-Item -LiteralPath (Join-Path $shared 'remux.mkv') -Destination $hiddenVideo
        $acl = Get-Acl -LiteralPath $hiddenVideo
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($user.SID, 'Read', 'Deny')))
        Set-Acl -LiteralPath $hiddenVideo -AclObject $acl
        Assert ((MediaRequest ($shareUrl + 'hidden.mkv?media=status')).Status -eq 403) 'Media jobs bypassed NTFS permissions.'
        Assert ((MediaRequest ($shareUrl + 'hidden.mkv?media=thumbnail')).Status -eq 403) 'Thumbnail bypassed NTFS permissions.'
        $workerStart = Get-Date
        $thumb = MediaRequest ($shareUrl + 'legacy.avi?media=thumbnail')
        Assert ($thumb.Status -eq 415) 'An uncached thumbnail should fall back to the browser without starting FFmpeg.'
        foreach ($case in @(@('remux.mkv', 'video/mp4'), @('legacy.avi', 'video/webm'), @('voice.wma', 'audio/ogg'))) {
            $name = $case[0]
            $expectedType = $case[1]
            $mediaState = $null
            for ($attempt = 0; $attempt -lt 120; $attempt++) {
                $status = Request ($shareUrl + "$name`?media=status")
                Assert ($status.Status -eq 200) "Media status request failed for $name."
                $mediaState = $status.Body | ConvertFrom-Json
                if ($mediaState.state -ne 'working') { break }
                Start-Sleep -Milliseconds 500
            }
            Assert ($mediaState.state -eq 'ready') "Video conversion failed for ${name}: $($mediaState.message)"
            $converted = MediaRequest ($shareUrl + "$name`?media=converted")
            Assert ($converted.Status -eq 200 -and $converted.Headers['Content-Type'] -eq $expectedType) "Converted type wrong for $name."
            Assert ($converted.Body.Length -gt 100) "Converted video empty for $name."
            if ($name -eq 'voice.wma') {
                Assert ([Text.Encoding]::ASCII.GetString($converted.Body, 0, 4) -eq 'OggS') 'Ogg audio signature missing.'
                Assert ([Text.Encoding]::ASCII.GetString($converted.Body).Contains('OpusHead')) 'Opus audio header missing.'
            } elseif ($name -eq 'legacy.avi') {
                Assert ($converted.Body[0] -eq 0x1A -and $converted.Body[1] -eq 0x45 -and $converted.Body[2] -eq 0xDF -and $converted.Body[3] -eq 0xA3) 'WebM signature missing.'
            } else {
                Assert ([Text.Encoding]::ASCII.GetString($converted.Body, 4, 4) -eq 'ftyp') 'MP4 signature missing.'
                # FFmpeg must run with the signed-in user's token, not SYSTEM's.
                $cache = Join-Path $env:ProgramData "SMB Share Manager\media\$($user.SID.Value)"
                $produced = Get-ChildItem -LiteralPath $cache -Filter '*.mp4' | Select-Object -First 1
                Assert ($produced) 'Converted video missing from user cache.'
                $owner = (Get-Acl -LiteralPath $produced.FullName).GetOwner([Security.Principal.SecurityIdentifier]).Value
                Assert ($owner -eq $user.SID.Value) "Video conversion did not run as the signed-in user (owner $owner)."
            }
            Assert ((MediaRequest ($shareUrl + "$name`?media=converted") 'bytes=0-9').Status -eq 206) 'Converted video range failed.'
            $source = Join-Path $shared $name
            $originalAcl = Get-Acl -LiteralPath $source
            $deniedAcl = Get-Acl -LiteralPath $source
            $deniedAcl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($user.SID, 'ReadData', 'Deny')))
            try {
                Set-Acl -LiteralPath $source -AclObject $deniedAcl
                Assert ((MediaRequest ($shareUrl + "$name`?media=converted")).Status -eq 403) 'Cached video bypassed revoked source read access.'
                if ($name -eq 'legacy.avi') {
                    Assert ((MediaRequest ($shareUrl + "$name`?media=thumbnail")).Status -eq 403) 'Cached thumbnail bypassed revoked source access.'
                }
            } finally { Set-Acl -LiteralPath $source -AclObject $originalAcl }
        }
        $popups = Get-WinEvent -FilterHashtable @{LogName='System'; Id=26; StartTime=$workerStart} -ErrorAction SilentlyContinue |
            Where-Object { $_.Message -match 'ffmpeg\.exe' -and $_.Message -match '0xc0000142' }
        Assert (-not $popups) 'FFmpeg startup triggered a Windows application error.'
    } else {
        $status = Request ($shareUrl + 'clip.mp4?media=status')
        Assert (($status.Body | ConvertFrom-Json).state -eq 'error') 'Missing FFmpeg must report an error.'
    }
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
    Write-Output 'PASS: HTTPS previews/downloads, video ranges and conversion, PDF assets, preview limits, sign-in, SMB/NTFS deny enforcement, path checks, and revocation.'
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
    if ($user) {
        $cache = Join-Path $env:ProgramData "SMB Share Manager\media\$($user.SID.Value)"
        if (Test-Path -LiteralPath $cache) { Remove-Item -LiteralPath $cache -Recurse -Force }
        Remove-LocalUser -SID $user.SID
    }
    # Remove the junction itself before recursive test cleanup.
    if (Test-Path -LiteralPath (Join-Path $shared 'junction')) {
        [IO.Directory]::Delete((Join-Path $shared 'junction'))
    }
    if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force }
}

