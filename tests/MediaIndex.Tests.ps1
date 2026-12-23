# SMB Share Manager | MediaIndex.Tests.ps1
# Author: Najam Khalil
# Exercise persistent folder snapshots with real SQLite across process restarts.

param([string]$SeedDirectory)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'BrowserAccess.ps1')
function Assert($ok, $message) { if (-not $ok) { throw $message } }

$indexType = [WebFolderServer].GetNestedType('LibraryIndex', 'NonPublic')
$snapshotType = [WebFolderServer].GetNestedType('FolderSnapshot', 'NonPublic')
Add-Type -AssemblyName System.Web.Extensions
$serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$storeType = [WebFolderServer].Assembly.GetType('MediaIndexStore')
$audioFilter = [WebFolderServer].GetField('LibraryAudio','NonPublic,Static').GetValue($null)
$visualFilter = [WebFolderServer].GetField('LibraryMedia','NonPublic,Static').GetValue($null)
foreach ($extension in @('.MP3','.flac','.m4a','.OGG','.wav','.wma','.opus','.aiff','.mka')) {
    Assert ($audioFilter.IsMatch($extension) -and -not $visualFilter.IsMatch($extension)) "Audio filter missed $extension"
}
foreach ($extension in @('.mp4','.mkv','.webm','.jpeg','.png','.xlsx','.docx','.txt','.exe')) {
    Assert (-not $audioFilter.IsMatch($extension)) "Non-audio extension indexed as music: $extension"
}
function Open-TestLibrary([string]$account) {
    $script:store = $storeType::Open($dir)
    Assert ($null -ne $store) 'Could not open Windows SQLite.'
    $script:index = [Activator]::CreateInstance($indexType, [object[]]@([string]$share, $account, $store))
}
function Close-TestLibrary {
    if ($index) { $index.Dispose() }
    if ($store) { $store.Dispose() }
}
function Save-TestFolder([string]$path) {
    $file = Get-Item -LiteralPath (Join-Path $path $name)
    $json = @{Entries=@(@{name=$name; directory=$false; size=$file.Length; modified=$file.LastWriteTimeUtc.ToString('o')})} | ConvertTo-Json -Depth 4
    $snapshot = $serializer.Deserialize($json, $snapshotType)
    $index.Put($path, $index.Revision, $indexType::Stamp($path), $snapshot)
}
function Read-TestFolder([string]$path) {
    $index.Get($path, '/share/' + (Split-Path $path -Leaf) + '/', $indexType::Stamp($path))
}

$dir = if ($SeedDirectory) { $SeedDirectory } else { Join-Path $env:TEMP ('MediaIndexTest-' + [guid]::NewGuid()) }
$share = Join-Path $dir 'share'
$name = "Sam's " + [char]0x2605 + '.jpg'
$paths = @('unchanged','added','removed','edited') | ForEach-Object { Join-Path $share $_ }
if ($SeedDirectory) {
    Open-TestLibrary 'account-a|share'
    try { foreach ($path in $paths) { Save-TestFolder $path } }
    finally { Close-TestLibrary }
    exit 0
}
try {
    foreach ($path in $paths) {
        $null = New-Item -ItemType Directory -Path $path -Force
        Set-Content -LiteralPath (Join-Path $path $name) -Value 'initial'
        [IO.Directory]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddHours(-1))
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -SeedDirectory $dir
    Assert ($LASTEXITCODE -eq 0) 'Index writer process failed.'
    Assert (Test-Path -LiteralPath (Join-Path $dir 'media-index.sqlite')) 'Missing database.'
    Set-Content -LiteralPath (Join-Path $paths[1] 'new.avi') -Value 'added'
    Remove-Item -LiteralPath (Join-Path $paths[2] $name)
    $stamp = [IO.Directory]::GetLastWriteTimeUtc($paths[3])
    Set-Content -LiteralPath (Join-Path $paths[3] $name) -Value 'new contents'
    [IO.Directory]::SetLastWriteTimeUtc($paths[3], $stamp)
    Open-TestLibrary 'account-b|share'
    Assert ($null -eq (Read-TestFolder $paths[0])) 'Snapshot crossed accounts.'
    Close-TestLibrary
    Open-TestLibrary 'account-a|share|audio'
    Assert ($null -eq (Read-TestFolder $paths[0])) 'Visual snapshot crossed into the music library.'
    Close-TestLibrary
    Open-TestLibrary 'account-a|share'
    $parent = $serializer.Deserialize('{"Entries":[{"name":"unchanged","directory":true,"url":"/share/unchanged/"},{"name":"added","directory":true,"url":"/share/added/"}]}', $snapshotType)
    $batch = [WebFolderServer].GetMethod('CachedChildren',[Reflection.BindingFlags]'NonPublic,Static').Invoke($null,[object[]]@($index, [string]$share, $parent, $true))
    Assert ($batch.Count -eq 1 -and $batch[0].url -eq '/share/unchanged/') 'Incorrect cached child listings.'
    Assert ($batch[0].saved -and $batch[0].reused -and $batch[0].files -eq 1 -and $batch[0].entries.Count -eq 0) 'Incorrect SQLite scan summary.'
    $restored = Read-TestFolder $paths[0]
    Assert ($restored.Entries[0].name -eq $name) 'Failed to restore a cached folder after restart.'
    Assert ($restored.Entries[0].url -eq ('/share/unchanged/' + [uri]::EscapeDataString($name))) 'URL was not rebuilt.'
    Assert ($null -eq (Read-TestFolder $paths[1])) 'Offline addition missed.'
    Assert ($null -eq (Read-TestFolder $paths[2])) 'Offline deletion missed.'
    $before = $index.Revision
    $null = Read-TestFolder $paths[3]
    for ($i=0; $i -lt 50 -and $index.Revision -eq $before; $i++) { Start-Sleep -Milliseconds 100 }
    Assert ($index.Revision -gt $before -and $null -eq (Read-TestFolder $paths[3])) 'In-place offline edit missed.'
    Assert ((Read-TestFolder $paths[0]).Version -eq $restored.Version) 'Unrelated folder invalidated.'
    $index.Put($share, $index.Revision, $indexType::Stamp($share), $parent)
    $partial = $index.Summary($share)
    Assert ($partial.done -eq 2 -and $partial.total -eq 3 -and $partial.files -eq 1) 'Partial scan counts were lost.'
    $child = $serializer.Deserialize('{"Entries":[{"name":"new.avi","directory":false}]}', $snapshotType)
    $index.Put($paths[1], $index.Revision, $indexType::Stamp($paths[1]), $child)
    $complete = $index.Summary($share)
    Assert ($complete.done -eq 3 -and $complete.saved -eq 3 -and $complete.total -eq 3 -and $complete.videos -eq 1) 'Another device cannot reuse the completed scan.'
    $feed = [WebFolderServer].GetMethod('MediaPage',[Reflection.BindingFlags]'NonPublic,Static')
    $videos = $feed.Invoke($null,[object[]]@($index, [string]$share, $true, 0))
    Assert ($videos.folders.Count -eq 1 -and $videos.folders[0].parts[0] -eq 'added' -and $videos.folders[0].entries[0].name -eq 'new.avi') 'Video feed returned the wrong media.'
    $all = $feed.Invoke($null,[object[]]@($index, [string]$share, $false, 0))
    Assert ($all.folders.Count -eq 2 -and $all.skipped -eq 0 -and $null -eq $all.next) 'Incomplete photo feed.'
    $tail = $feed.Invoke($null,[object[]]@($index, [string]$share, $false, 1))
    Assert ($tail.folders.Count -eq 1 -and $tail.folders[0].entries[0].name -eq $all.folders[1].entries[0].name) 'Incorrect page offset.'
    $before = $index.Revision
    Set-Content -LiteralPath (Join-Path $paths[0] $name) -Value 'live edit'
    for ($i=0; $i -lt 50 -and $index.Revision -eq $before; $i++) { Start-Sleep -Milliseconds 100 }
    Assert ($null -eq (Read-TestFolder $paths[0])) 'Live update missed.'
    $after = $feed.Invoke($null,[object[]]@($index, [string]$share, $false, 0))
    Assert ($after.folders.Count -eq 1 -and $after.skipped -eq 1) 'Invalidated listing still visible in the feed.'
    Assert ($index.Summary($share).done -lt 3) 'Stale totals returned after a live change.'
    Close-TestLibrary
    Open-TestLibrary 'account-a|share'
    Assert ($null -eq (Read-TestFolder $paths[0])) 'Invalidated record returned from disk.'
    Write-Output 'PASS: SQLite restart, Unicode names, account isolation, offline changes, live invalidation.'
} finally {
    Close-TestLibrary
    if ((Split-Path $dir -Parent) -eq $env:TEMP.TrimEnd('\') -and (Split-Path $dir -Leaf) -match '^MediaIndexTest-[0-9a-f-]{36}$') {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}
