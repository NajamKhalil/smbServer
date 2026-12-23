# SMB Share Manager | BackgroundIndex.Tests.ps1
# Author: Najam Khalil
# Exercise the real server worker without opening a port or signing in.

$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'BrowserAccess.ps1')
$dir = Join-Path $env:TEMP ('BackgroundIndexTest-' + [guid]::NewGuid())
$share = Join-Path $dir 'share'
$nested = Join-Path $share 'nested folder'
$stable = Join-Path $share 'unchanged'
$grant = New-Object BrowserGrant
$grant.Name = 'Test'
$grant.Root = $share
$catalogs = [WebFolderServer].GetField('catalogs','NonPublic,Instance')
function Assert($ok, $message) { if (-not $ok) { throw $message } }
function Start-TestIndexer {
    $script:server = New-Object WebFolderServer
    Assert ($server.OpenMediaIndex($dir)) 'SQLite unavailable.'
    $server.Update([BrowserGrant[]]@($grant))
    $map = $catalogs.GetValue($server)
    $script:visual = $map["catalog-visual|Test|$share"]
    $script:audio = $map["catalog-audio|Test|$share"]
    Assert ($visual -and $audio) 'Worker catalogs were not initialized.'
}
function Wait-ForIndex([int]$folders, [int]$pictures, [int]$videos, [int]$songs) {
    for ($i = 0; $i -lt 160; $i++) {
        $v = $visual.Summary($share)
        $a = $audio.Summary($share)
        if ($v -and $a -and $v.done -eq $folders -and $a.done -eq $folders -and
            $a.files -eq $songs -and $v.files -eq ($pictures + $videos) -and
            $v.videos -eq $videos -and $v.saved -eq $folders -and $a.saved -eq $folders) { return }
        Start-Sleep -Milliseconds 100
    }
    throw "Timed out waiting for $folders folders, $pictures images, $videos videos and $songs songs. Visual $v Audio $a"
}
function Get-TestSnapshot($index, $path) {
    return $index.Peek($path, $index.GetType()::Stamp($path))
}
try {
    $null = New-Item -ItemType Directory -Path $nested -Force
    $null = New-Item -ItemType Directory -Path $stable
    Set-Content -LiteralPath (Join-Path $stable 'picture.jpg') -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $nested 'track.flac') -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $nested 'note.txt') -Value 'ignored'
    $clip = Join-Path $nested 'clip.mp4'
    Set-Content -LiteralPath $clip -Value 'fixture'
    Start-TestIndexer
    Wait-ForIndex 3 1 1 1
    $version = (Get-TestSnapshot $visual $stable).Version
    Assert ($version -and -not $server.IsRunning) 'Background indexing required an HTTP session.'
    $server.Dispose()
    Set-Content -LiteralPath (Join-Path $nested 'offline.mp3') -Value 'fixture'
    Start-TestIndexer
    Wait-ForIndex 3 1 1 2
    Assert ((Get-TestSnapshot $visual $stable).Version -eq $version) 'Unchanged sibling was rebuilt on restart.'
    $sub = Join-Path $nested 'added'
    $null = New-Item -ItemType Directory -Path $sub
    Set-Content -LiteralPath (Join-Path $sub 'live.png') -Value 'fixture'
    Wait-ForIndex 4 2 1 2
    Add-Content -LiteralPath $clip -Value 'changed'
    $length = (Get-Item -LiteralPath $clip).Length
    for ($i = 0; $i -lt 100; $i++) {
        $snapshot = Get-TestSnapshot $visual $nested
        if ($snapshot -and ($snapshot.Entries | Where-Object name -eq 'clip.mp4').size -eq $length) { break }
        Start-Sleep -Milliseconds 100
    }
    Assert ($i -lt 100) 'In-place video change missed.'
    Remove-Item -LiteralPath $clip
    Wait-ForIndex 4 2 0 2
    Rename-Item -LiteralPath (Join-Path $sub 'live.png') -NewName 'live.wav'
    Wait-ForIndex 4 1 0 3
    $server.Update([BrowserGrant[]]@())
    Assert ($catalogs.GetValue($server).Count -eq 0) 'Disabled share still being indexed.'
    Write-Output 'PASS: no browser, SQLite reuse, offline and live changes, nested folders, format isolation and share removal.'
} finally {
    if ($server) { $server.Dispose() }
    if ((Split-Path $dir -Parent) -eq $env:TEMP.TrimEnd('\') -and (Split-Path $dir -Leaf) -match '^BackgroundIndexTest-[0-9a-f-]{36}$') {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}
