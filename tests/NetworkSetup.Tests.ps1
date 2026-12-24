# SMB Share Manager | NetworkSetup.Tests.ps1
# Author: Najam Khalil
# Exercise automatic network configuration and restore with mocked Windows commands.

# Non-destructive regression checks for trusted network setup and restore.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'NetworkSetup.ps1')

$script:NetworkBackupDirectory = Join-Path $env:TEMP ('smb-network-test-' + [guid]::NewGuid())
$script:NetworkBackup = Join-Path $script:NetworkBackupDirectory 'network-backup.json'
$script:WebConfigDirectory = Join-Path $env:TEMP ('smb-network-web-' + [guid]::NewGuid())
$script:FirewallName = 'SmbShareManager-Private-LAN'
$script:WebFirewall = 'SmbShareManager-Browser-Private-LAN'
$script:RedirectFirewall = 'SmbShareManager-Browser-Redirect'
$script:WebPort = 8443
$script:WebGrants = @{}
$script:WebServer = $null
$script:isAdmin = $true
$script:failProfileChange = $false
$script:serviceStatus = 'Running'
$script:profileChanges = @()
$script:firewallRules = @{}
$script:reports = @()

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Test-NetworkAdministrator { return $script:isAdmin }
function Get-NetConnectionProfile {
    [CmdletBinding()] param()
    return @($script:profiles | ForEach-Object {
        [pscustomobject]@{
            Name = $_.Name
            InterfaceAlias = $_.InterfaceAlias
            InterfaceIndex = $_.InterfaceIndex
            NetworkCategory = $_.NetworkCategory
        }
    })
}
function Set-NetConnectionProfile {
    [CmdletBinding()] param([int]$InterfaceIndex, [string]$NetworkCategory)
    if ($script:failProfileChange) { throw 'Access is denied by policy.' }
    $script:profileChanges += [pscustomobject]@{ InterfaceIndex = $InterfaceIndex; Category = $NetworkCategory }
    $target = $script:profiles | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex } | Select-Object -First 1
    if (-not $target) { throw 'Profile not found.' }
    $target.NetworkCategory = $NetworkCategory
}
function Get-NetAdapter {
    [CmdletBinding()] param()
    return @($script:adapters)
}
function Get-NetIPAddress {
    [CmdletBinding()] param([string]$AddressFamily, [int[]]$InterfaceIndex)
    $result = @($script:addresses | Where-Object {
        $null -eq $InterfaceIndex -or $_.InterfaceIndex -in $InterfaceIndex
    })
    return $result
}
function Get-NetFirewallRule {
    [CmdletBinding()] param([string]$Name)
    if ($Name) {
        if ($script:firewallRules.ContainsKey($Name)) { return $script:firewallRules[$Name] }
        return $null
    }
    return @($script:firewallRules.Values)
}
function Remove-NetFirewallRule {
    [CmdletBinding()] param([string]$Name)
    if ($script:firewallRules.ContainsKey($Name)) { $script:firewallRules.Remove($Name) }
}
function New-NetFirewallRule {
    [CmdletBinding()] param(
        [string]$Name, [string]$DisplayName, $Enabled = $true, [string]$Profile,
        [string]$Direction, [string]$Action, [string]$Protocol,
        $LocalPort, $RemotePort, $LocalAddress, $RemoteAddress, $Program,
        [string]$EdgeTraversalPolicy
    )
    $enabledBool = ($Enabled -eq $true -or [string]$Enabled -eq 'True')
    $rule = [pscustomobject]@{
        Name = $Name
        DisplayName = $DisplayName
        Enabled = $enabledBool
        Profile = if ($Profile) { $Profile } else { 'Any' }
        Direction = if ($Direction) { $Direction } else { 'Inbound' }
        Action = if ($Action) { $Action } else { 'Allow' }
        EdgeTraversalPolicy = $EdgeTraversalPolicy
        PortFilter = [pscustomobject]@{
            Protocol = if ($Protocol) { $Protocol } else { 'Any' }
            LocalPort = @($LocalPort | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
            RemotePort = @($RemotePort | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        }
        AddressFilter = [pscustomobject]@{
            LocalAddress = @($LocalAddress | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
            RemoteAddress = @($RemoteAddress | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        }
        ApplicationFilter = [pscustomobject]@{
            Program = if ($Program) { $Program } else { 'Any' }
        }
    }
    $script:firewallRules[$Name] = $rule
}
function Get-NetFirewallPortFilter {
    [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject)
    process { if ($InputObject) { $InputObject.PortFilter } }
}
function Get-NetFirewallAddressFilter {
    [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject)
    process { if ($InputObject) { $InputObject.AddressFilter } }
}
function Get-NetFirewallApplicationFilter {
    [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject)
    process { if ($InputObject) { $InputObject.ApplicationFilter } }
}
function Get-Service {
    [CmdletBinding()] param([string]$Name)
    return [pscustomobject]@{ Name = $Name; Status = $script:serviceStatus }
}
function Start-Service {
    [CmdletBinding()] param([string]$Name)
    $script:serviceStatus = 'Running'
}
function Set-BrowserLanFirewallRule {
    New-NetFirewallRule -Name $script:WebFirewall -DisplayName 'SMB Share Manager - Browser Private LAN' `
        -Direction Inbound -Action Allow -Profile Private -Protocol TCP -LocalPort $script:WebPort `
        -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block | Out-Null
}

function Reset-Fixture {
    $script:NetworkBackupDirectory = Join-Path $env:TEMP ('smb-network-test-' + [guid]::NewGuid())
    $script:NetworkBackup = Join-Path $script:NetworkBackupDirectory 'network-backup.json'
    $script:profiles = @(
        [pscustomobject]@{ Name = 'HomeNet'; InterfaceAlias = 'Ethernet 2'; InterfaceIndex = 5; NetworkCategory = 'Public' },
        [pscustomobject]@{ Name = 'GuestWiFi'; InterfaceAlias = 'Wi-Fi'; InterfaceIndex = 7; NetworkCategory = 'Public' }
    )
    $script:adapters = @(
        [pscustomobject]@{ Name = 'Ethernet 2'; InterfaceDescription = 'Realtek Ethernet'; InterfaceIndex = 5; PhysicalMediaType = '802.3'; MediaType = '802.3' },
        [pscustomobject]@{ Name = 'Wi-Fi'; InterfaceDescription = 'Wireless Adapter'; InterfaceIndex = 7; PhysicalMediaType = 'Native 802.11'; MediaType = 'Native 802.11' }
    )
    $script:addresses = @(
        [pscustomobject]@{ InterfaceIndex = 5; IPAddress = '192.168.1.50' },
        [pscustomobject]@{ InterfaceIndex = 5; IPAddress = '169.254.2.2' },
        [pscustomobject]@{ InterfaceIndex = 7; IPAddress = '10.0.0.8' }
    )
    $script:serviceStatus = 'Running'
    $script:profileChanges = @()
    $script:firewallRules = @{}
    $script:reports = @()
    $script:WebGrants = @{}
    $script:WebServer = $null
    $script:isAdmin = $true
    $script:failProfileChange = $false
}
function New-TestRule([string]$Name, [bool]$Enabled, [string]$RemoteAddress) {
    New-NetFirewallRule -Name $Name -DisplayName 'Existing rule' -Enabled $Enabled -Profile Private `
        -Direction Inbound -Action Allow -Protocol TCP -LocalPort 445 -RemoteAddress $RemoteAddress `
        -EdgeTraversalPolicy Block | Out-Null
}

try {
    Reset-Fixture
    $detected = @(Get-AvailableNetworks)
    Assert ($detected.Count -eq 2) 'Expected both Ethernet and Wi-Fi connections to be detected.'
    Assert (($detected | Where-Object Type -eq 'Ethernet').Name -eq 'HomeNet') 'Ethernet connection not detected.'
    Assert (($detected | Where-Object Type -eq 'Wi-Fi').Name -eq 'GuestWiFi') 'Wi-Fi connection not detected.'
    Assert (((@($detected | Where-Object Name -eq 'HomeNet')[0].IPv4) -join ',') -eq '192.168.1.50') 'APIPA address should not be listed as LAN IPv4.'

    # Configure a Public trusted network; another Public network must remain unchanged.
    New-TestRule -Name 'Unrelated-Rule' -Enabled $true -RemoteAddress '10.9.9.0/24'
    $script:WebGrants = @{ 'Test' = $true }
    $ethernet = @($detected | Where-Object Name -eq 'HomeNet')[0]
    $reports = New-Object System.Collections.ArrayList
    $result = Invoke-NetworkAutoSetup -Network $ethernet -ReportCallback { param($s, $st, $d) $null = $reports.Add([pscustomobject]@{ Step = $s; Status = $st; Detail = $d }) }
    Assert $result.Success "Setup failed: $($result.Message)"
    Assert (($script:profiles | Where-Object Name -eq 'HomeNet').NetworkCategory -eq 'Private') 'Trusted network was not set to Private.'
    Assert (($script:profiles | Where-Object Name -eq 'GuestWiFi').NetworkCategory -eq 'Public') 'Unselected network was changed.'
    Assert ($script:profileChanges.Count -eq 1 -and $script:profileChanges[0].InterfaceIndex -eq 5) 'Only the selected network should be set to Private.'
    $smb = $script:firewallRules[$script:FirewallName]
    Assert ($smb -and $smb.Enabled -and $smb.Profile -eq 'Private' -and (@($smb.PortFilter.LocalPort)[0] -eq '445')) 'SMB Private LAN rule was not created correctly.'
    Assert ((@($smb.AddressFilter.RemoteAddress)[0] -eq 'LocalSubnet') -and $smb.EdgeTraversalPolicy -eq 'Block') 'SMB rule must stay local-subnet only with edge traversal blocked.'
    Assert ($script:firewallRules[$script:WebFirewall]) 'Browser firewall rule was not refreshed for active browser folders.'
    Assert ($script:firewallRules['Unrelated-Rule']) 'Unrelated firewall rule was changed.'
    Assert (Test-Path -LiteralPath $script:NetworkBackup) 'Restore point was not saved.'
    Assert (@($reports | Where-Object Status -eq 'Failed').Count -eq 0) 'Setup reported a failed step.'
    Assert (@($reports | Where-Object { $_.Step -eq 'Configure browser firewall' -and $_.Status -eq 'Done' }).Count -eq 1) 'Browser firewall step did not finish.'
    Assert ($result.Message -like '*192.168.1.50*') 'Summary did not include the private IPv4 address.'

    $reports.Clear()
    $result = Restore-NetworkSettings -ReportCallback { param($s, $st, $d) $null = $reports.Add([pscustomobject]@{ Step = $s; Status = $st; Detail = $d }) }
    Assert $result.Success "Restore failed: $($result.Message)"
    Assert (($script:profiles | Where-Object Name -eq 'HomeNet').NetworkCategory -eq 'Public') 'Previous Public profile was not restored.'
    Assert (($script:profiles | Where-Object Name -eq 'GuestWiFi').NetworkCategory -eq 'Public') 'Unselected network changed during restore.'
    Assert (-not $script:firewallRules.ContainsKey($script:FirewallName)) 'Newly created SMB rule was not removed on restore.'
    Assert (-not $script:firewallRules.ContainsKey($script:WebFirewall)) 'Newly created browser rule was not removed on restore.'
    Assert ($script:firewallRules['Unrelated-Rule']) 'Unrelated firewall rule was lost on restore.'
    Assert (-not (Test-Path -LiteralPath $script:NetworkBackup)) 'Restore point was not cleared after a successful restore.'
    $result = Restore-NetworkSettings
    Assert (-not $result.Success) 'Restore should fail when no saved settings exist.'

    # A pre-existing disabled rule with a custom scope must be restored as it was.
    Reset-Fixture
    New-TestRule -Name $script:FirewallName -Enabled $false -RemoteAddress '192.168.1.0/24'
    $detected = @(Get-AvailableNetworks)
    $ethernet = @($detected | Where-Object Name -eq 'HomeNet')[0]
    $result = Invoke-NetworkAutoSetup -Network $ethernet
    Assert $result.Success "Setup failed with an existing rule: $($result.Message)"
    Assert ($script:firewallRules[$script:FirewallName].Enabled) 'Configuration should enable the app SMB rule.'
    Assert ((@($script:firewallRules[$script:FirewallName].AddressFilter.RemoteAddress)[0]) -eq 'LocalSubnet') 'Configuration should scope the app SMB rule to LocalSubnet.'
    $result = Restore-NetworkSettings
    Assert $result.Success "Restore of existing rule failed: $($result.Message)"
    $restored = $script:firewallRules[$script:FirewallName]
    Assert ($restored -and -not $restored.Enabled) 'Previously disabled rule was not restored disabled.'
    Assert ((@($restored.AddressFilter.RemoteAddress)[0]) -eq '192.168.1.0/24') 'Previous rule scope was not restored.'

    # Policy failure must stop setup, preserve the restore point, and keep the network unchanged.
    Reset-Fixture
    $script:failProfileChange = $true
    $detected = @(Get-AvailableNetworks)
    $ethernet = @($detected | Where-Object Name -eq 'HomeNet')[0]
    $reports = New-Object System.Collections.ArrayList
    $result = Invoke-NetworkAutoSetup -Network $ethernet -ReportCallback { param($s, $st, $d) $null = $reports.Add([pscustomobject]@{ Step = $s; Status = $st; Detail = $d }) }
    Assert (-not $result.Success) 'Policy failure should be reported as a failed setup.'
    Assert ($result.Message -like '*organization policy*') 'Policy failure message should explain organizational restrictions.'
    Assert (($script:profiles | Where-Object Name -eq 'HomeNet').NetworkCategory -eq 'Public') 'Failed setup changed the network category.'
    Assert (-not $script:firewallRules.ContainsKey($script:FirewallName)) 'Failed setup created a firewall rule.'
    Assert (Test-Path -LiteralPath $script:NetworkBackup) 'Failed setup should keep the restore point.'
    Assert (@($reports | Where-Object Status -eq 'Failed').Count -eq 1) 'Failed step was not reported.'
    Assert (@($reports | Where-Object Status -eq 'Not run').Count -ge 1) 'Remaining steps were not marked Not run.'
    $script:failProfileChange = $false
    $result = Restore-NetworkSettings
    Assert $result.Success "Restore after failure failed: $($result.Message)"
    Assert (-not (Test-Path -LiteralPath $script:NetworkBackup)) 'Restore after failure did not clear the restore point.'

    # Restore must not change a different network that later appears on the same adapter.
    Reset-Fixture
    $detected = @(Get-AvailableNetworks)
    $ethernet = @($detected | Where-Object Name -eq 'HomeNet')[0]
    $result = Invoke-NetworkAutoSetup -Network $ethernet
    Assert $result.Success "Setup before skipped restore failed: $($result.Message)"
    $script:profiles[0].Name = 'CoffeeShopWiFi'
    $result = Restore-NetworkSettings
    Assert $result.Success "Skipped profile restore should still restore firewall settings: $($result.Message)"
    Assert ($result.Message -like '*could not be restored*') 'Skipped profile restore should explain what was skipped.'
    Assert (($script:profiles | Where-Object InterfaceIndex -eq 5).NetworkCategory -eq 'Private') 'A different network on the same adapter was changed during restore.'
    Assert (-not $script:firewallRules.ContainsKey($script:FirewallName)) 'Firewall rule was not restored when the profile was skipped.'
    Assert (Test-Path -LiteralPath $script:NetworkBackup) 'Skipped profile restore should keep the restore point for a later retry.'

    # Non-administrator execution must be rejected before saving or changing anything.
    Reset-Fixture
    $script:isAdmin = $false
    $detected = @(Get-AvailableNetworks)
    $ethernet = @($detected | Where-Object Name -eq 'HomeNet')[0]
    $result = Invoke-NetworkAutoSetup -Network $ethernet
    Assert (-not $result.Success -and $result.Message -like '*Administrator*') 'Non-administrator setup should be rejected.'
    Assert (-not (Test-Path -LiteralPath $script:NetworkBackup)) 'Rejected setup should not save a restore point.'

    Write-Output 'PASS: trusted network detection, private profile/firewall setup, public-network protection, policy errors, and restore.'
} finally {
    if (Test-Path -LiteralPath $script:NetworkBackupDirectory) {
        Remove-Item -LiteralPath $script:NetworkBackupDirectory -Recurse -Force
    }
    if (Test-Path -LiteralPath $script:WebConfigDirectory) {
        Remove-Item -LiteralPath $script:WebConfigDirectory -Recurse -Force
    }
}
