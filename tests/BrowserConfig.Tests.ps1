# SMB Share Manager | BrowserConfig.Tests.ps1
# Author: Najam Khalil
# Check saved browser access settings.

# Non-destructive regression checks for saved browser configuration.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'BrowserAccess.ps1')
function Sync-BrowserShares {}
$script:WebConfig = Join-Path $env:TEMP ("browser-config-test-" + [guid]::NewGuid() + ".json")
try {
    foreach ($count in 0, 1, 2) {
        $entries = @(
            for ($i = 0; $i -lt $count; $i++) {
                @{ Name = "share$i"; Root = "C:\test$i"; Token = ('a' * 43) }
            }
        )
        ConvertTo-Json -InputObject $entries | Set-Content -LiteralPath $script:WebConfig -Encoding UTF8
        $script:WebGrants = @{}
        Initialize-BrowserAccess
        if ($script:WebGrants.Count -ne $count) { throw "Expected $count grants, got $($script:WebGrants.Count)" }
        for ($i = 0; $i -lt $count; $i++) {
            $grant = $script:WebGrants["share$i"]
            if ($grant.Name -ne "share$i" -or $grant.Root -ne "C:\test$i") { throw "Grant $i did not round-trip" }
        }
    }
    '{"Name":"bad","Root":""}' | Set-Content -LiteralPath $script:WebConfig -Encoding UTF8
    function Get-BrowserLanIp { '192.168.1.9' }
    if ((Get-BrowserIpUrl 'share0') -ne 'https://192.168.1.9:8443') { throw 'Unexpected IP URL' }
    if ((Get-BrowserUrl 'share1') -ne "https://$($env:COMPUTERNAME):8443") { throw 'Unexpected hostname URL' }
    $rejected = $false
    try { Initialize-BrowserAccess } catch {
        if ($_.Exception.Message -eq 'Invalid saved browser configuration.') { $rejected = $true } else { throw }
    }
    if (-not $rejected) { throw 'Invalid grant was accepted' }
    # Exercise the per-folder browser switch without touching firewall or disk.
    function Get-NetConnectionProfile { [pscustomobject]@{ NetworkCategory = 'Private' } }
    function Get-SmbShare { [pscustomobject]@{ Path = $PSScriptRoot } }
    function Get-NetFirewallRule {}
    function New-NetFirewallRule {}
    function Save-BrowserConfig { if ($script:FailSave) { throw 'Simulated save failure' } }
    $script:WebGrants = @{}
    $script:FailSave = $false
    Set-ShareBrowserAccess 'Test' $true
    if (-not $script:WebGrants.ContainsKey('Test')) { throw 'Browser enable failed' }
    $script:FailSave = $true
    try { Set-ShareBrowserAccess 'Test' $false } catch {
        if ($_.Exception.Message -ne 'Simulated save failure') { throw }
    }
    if (-not $script:WebGrants.ContainsKey('Test')) { throw 'Failed disable lost the previous grant' }
    $script:FailSave = $false
    Set-ShareBrowserAccess 'Test' $false
    if ($script:WebGrants.Count) { throw 'Browser disable failed' }
    $script:FailSave = $true
    try { Set-ShareBrowserAccess 'Test' $true } catch {
        if ($_.Exception.Message -ne 'Simulated save failure') { throw }
    }
    if ($script:WebGrants.Count) { throw 'Failed enable left a browser grant' }
    Write-Host 'Browser configuration regression checks passed.'
} finally {
    Remove-Item -LiteralPath $script:WebConfig -ErrorAction SilentlyContinue
}
