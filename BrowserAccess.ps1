# SMB Share Manager | BrowserAccess.ps1
# Author: Najam Khalil
# Manage browser access settings and shared folder grants.

$script:WebServer = $null
$script:WebGrants = @{}
$script:WebPort = 8443
$script:RedirectFirewall = 'SmbShareManager-Browser-Redirect'
$script:RedirectIp = $null
$script:WebFirewall = 'SmbShareManager-Browser-Private-LAN'
$script:WebConfigDirectory = Join-Path $env:ProgramData 'SMB Share Manager'
$script:WebConfig = Join-Path $script:WebConfigDirectory 'browser.json'
Add-Type -Path @((Join-Path $PSScriptRoot 'BrowserServer.cs'), (Join-Path $PSScriptRoot 'MediaIndex.cs')) -ReferencedAssemblies 'System.Web.Extensions.dll','System.IO.Compression.dll'
. (Join-Path $PSScriptRoot 'BrowserTls.ps1')

function Initialize-BrowserConfigDirectory {
    $null = New-Item -ItemType Directory -Path $script:WebConfigDirectory -Force
    if ((Get-Item -LiteralPath $script:WebConfigDirectory).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Browser configuration directory cannot be a link.'
    }
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($id in @('S-1-5-32-544', 'S-1-5-18')) {
        $sid = New-Object Security.Principal.SecurityIdentifier($id)
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
            $sid, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    Set-Acl -LiteralPath $script:WebConfigDirectory -AclObject $acl
}

function Save-BrowserConfig {
    Initialize-BrowserConfigDirectory
    $entries = @($script:WebGrants.Values | ForEach-Object {
        @{ Name = $_.Name; Root = $_.Root }
    })
    $temporary = Join-Path $script:WebConfigDirectory ([guid]::NewGuid().ToString() + '.tmp')
    try {
        ConvertTo-Json -InputObject $entries | Set-Content -LiteralPath $temporary -Encoding UTF8
        Move-Item -LiteralPath $temporary -Destination $script:WebConfig -Force
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Stop-BrowserRedirect {
    if (Get-NetFirewallRule -Name $script:RedirectFirewall -ErrorAction SilentlyContinue) {
        Remove-NetFirewallRule -Name $script:RedirectFirewall
    }
    $script:RedirectIp = $null
    if ($script:WebServer) { $script:WebServer.SetRedirect($null, 80) }
}

function Sync-BrowserRedirect {
    try {
        $ip = Get-BrowserLanIp
        if ($ip -and $ip -eq $script:RedirectIp) { return }
        Stop-BrowserRedirect
        if (-not $ip) { return }
        # Keep existing web servers and their firewall settings untouched.
        if (Get-NetTCPConnection -State Listen -LocalPort 80 -ErrorAction SilentlyContinue) { return }
        $script:WebServer.SetRedirect([Net.IPAddress]$ip, 80)
        New-NetFirewallRule -Name $script:RedirectFirewall -DisplayName 'SMB Share Manager - HTTPS redirect' `
            -Direction Inbound -Action Allow -Profile Private -Protocol TCP -LocalPort 80 -Program System `
            -LocalAddress $ip -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block -ErrorAction Stop | Out-Null
        $script:RedirectIp = $ip
    } catch {
        # The optional shortcut must never prevent direct HTTPS access.
        Stop-BrowserRedirect
        Write-Warning "IP shortcut unavailable. Use HTTPS on port $script:WebPort. $_"
    }
}

function Sync-BrowserShares {
    $active = @()
    $changed = $false
    foreach ($entry in @($script:WebGrants.Values)) {
        $share = Get-SmbShare -Name $entry.Name -ErrorAction SilentlyContinue
        # A share recreated with a different folder must not inherit a browser link.
        if ($share -and -not $share.Special -and $share.Path -eq $entry.Root) { $active += $entry }
        else {
            $script:WebGrants.Remove($entry.Name)
            $changed = $true
        }
    }
    if ($active.Count -gt 0) {
        if (-not $script:WebServer) {
            $null = Initialize-BrowserTls
            $server = New-Object WebFolderServer
            try {
                $server.LoadAssets($PSScriptRoot)
                if (-not $server.OpenMediaIndex($script:WebConfigDirectory)) {
                    Write-Warning 'SQLite media index unavailable. Folder listings will be cached in memory only.'
                }
                $server.Start($script:WebPort)
            }
            catch { $server.Dispose(); throw "Browser server could not start on port $($script:WebPort). $($_.Exception.Message)" }
            $script:WebServer = $server
        }
        $script:WebServer.Update([BrowserGrant[]]$active)
        Sync-BrowserRedirect
    } elseif ($script:WebServer) {
        Stop-BrowserRedirect
        $script:WebServer.Dispose()
        $script:WebServer = $null
    }
    if ($changed) { Save-BrowserConfig }
}

function Get-BrowserLanIp {
    $privateIndexes = @(Get-NetConnectionProfile | Where-Object NetworkCategory -eq 'Private' |
        Select-Object -ExpandProperty InterfaceIndex)
    return Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
        $_.InterfaceIndex -in $privateIndexes -and $_.IPAddress -notmatch '^(127\.|169\.254\.)'
    } | Select-Object -First 1 -ExpandProperty IPAddress
}

function Get-BrowserUrl([string]$Name) {
    $entry = $script:WebGrants[$Name]
    if (-not $entry) { throw 'Enable browser access for this folder first.' }
    return "https://$($env:COMPUTERNAME):$($script:WebPort)"
}

function Get-BrowserIpUrl([string]$Name) {
    $entry = $script:WebGrants[$Name]
    if (-not $entry) { throw 'Enable browser access for this folder first.' }
    $ip = Get-BrowserLanIp
    if (-not $ip) { throw 'Connect this PC to a Private network first.' }
    return "https://${ip}:$($script:WebPort)"
}

function Set-BrowserLanFirewallRule {
    if (Get-NetFirewallRule -Name $script:WebFirewall -ErrorAction SilentlyContinue) {
        Remove-NetFirewallRule -Name $script:WebFirewall -ErrorAction Stop
    }
    New-NetFirewallRule -Name $script:WebFirewall -DisplayName 'SMB Share Manager - Browser Private LAN' `
        -Direction Inbound -Action Allow -Profile Private -Protocol TCP -LocalPort $script:WebPort `
        -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block -ErrorAction Stop | Out-Null
}

function Set-ShareBrowserAccess([string]$Name, [bool]$Enabled) {
    if ($Enabled -eq $script:WebGrants.ContainsKey($Name)) { return }
    if ($Enabled) {
        if (-not @(Get-NetConnectionProfile | Where-Object NetworkCategory -eq 'Private').Count) {
            throw 'Set your trusted LAN to Private first.'
        }
        $share = Get-SmbShare -Name $Name
        $null = [WebFolderServer]::Resolve($share.Path, [string[]]@())
        $entry = New-Object BrowserGrant
        $entry.Name = $Name
        $entry.Root = $share.Path
        $script:WebGrants[$Name] = $entry
        try {
            Sync-BrowserShares
            Set-BrowserLanFirewallRule
            Save-BrowserConfig
        } catch {
            $script:WebGrants.Remove($Name)
            Sync-BrowserShares
            throw
        }
    } else {
        $entry = $script:WebGrants[$Name]
        $script:WebGrants.Remove($Name)
        try { Sync-BrowserShares; Save-BrowserConfig }
        catch { $script:WebGrants[$Name] = $entry; Sync-BrowserShares; throw }
    }
}

function Show-BrowserAccess {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'Browser access'
    $dialog.ClientSize = New-Object Drawing.Size(740, 370)
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.StartPosition = 'CenterParent'
    $dialog.Font = $form.Font
    $null = Add-Label $dialog 'One address opens all enabled folders you can browse after signing in.' 20 20 700
    $null = Add-Label $dialog 'Sign in with the same Windows account and password used for SMB.' 20 53 700
    $null = Add-Label $dialog 'Trust this PC''s exported certificate on your devices before entering credentials.' 20 77 700
    $choices = New-Object Windows.Forms.ComboBox
    $choices.SetBounds(20, 118, 700, 28)
    $choices.DropDownStyle = 'DropDownList'
    foreach ($share in @(Get-SmbShare | Where-Object { -not $_.Special } | Sort-Object Name)) {
        $null = $choices.Items.Add($share.Name)
    }
    $dialog.Controls.Add($choices)
    $urlBox = Add-TextBox $dialog 20 168 700
    $urlBox.ReadOnly = $true
    $choices.Add_SelectedIndexChanged({
        if ($script:WebGrants.ContainsKey([string]$choices.SelectedItem)) {
            try { $urlBox.Text = Get-BrowserUrl ([string]$choices.SelectedItem) }
            catch { $urlBox.Text = 'Enabled; select a folder and use Copy IP link if needed.' }
        } else { $urlBox.Text = 'Browser access is not enabled for this folder.' }
    })
    if ($choices.Items.Count -gt 0) { $choices.SelectedIndex = 0 }
    $null = Add-Button $dialog 'Enable / copy link' 20 225 160 {
        Invoke-UiAction {
            if (-not $choices.SelectedItem) { throw 'Create an SMB share first.' }
            $name = [string]$choices.SelectedItem
            Set-ShareBrowserAccess $name $true
            $urlBox.Text = Get-BrowserUrl $name
            [Windows.Forms.Clipboard]::SetText($urlBox.Text)
            $status.Text = 'Browser link copied. Sign in with the SMB account and its password.'
        }
    }
    $null = Add-Button $dialog 'Copy IP link' 190 225 120 {
        Invoke-UiAction {
            if (-not $choices.SelectedItem) { throw 'Select a folder first.' }
            $name = [string]$choices.SelectedItem
            $urlBox.Text = Get-BrowserIpUrl $name
            [Windows.Forms.Clipboard]::SetText($urlBox.Text)
            $status.Text = if ($script:RedirectIp) { "HTTPS link copied. You can also type $script:RedirectIp in your browser." }
                else { 'HTTPS link copied. Use the full address including the port.' }
        }
    }
    $null = Add-Button $dialog 'Disable folder' 320 225 170 {
        Invoke-UiAction {
            if (-not $choices.SelectedItem) { throw 'Select a folder first.' }
            Set-ShareBrowserAccess ([string]$choices.SelectedItem) $false
            $urlBox.Text = 'Browser access disabled for this folder.'
        }
    }
    $null = Add-Button $dialog 'Export HTTPS certificate' 500 225 210 {
        Invoke-UiAction { Export-BrowserCertificate }
    }
    $null = Add-Label $dialog 'Port 8443 · Read/write follows your SMB share and folder permissions.' 20 285 700 28
    $null = Add-Label $dialog 'Keep the app running in the tray. No passwords are stored in app settings.' 20 315 700 28
    try { $null = $dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Initialize-BrowserAccess {
    if (Test-Path -LiteralPath $script:WebConfig) {
        $entries = Get-Content -LiteralPath $script:WebConfig -Raw | ConvertFrom-Json
        foreach ($item in $entries) {
            if (-not $item.Name -or -not $item.Root) {
                throw 'Invalid saved browser configuration.'
            }
            $entry = New-Object BrowserGrant
            $entry.Name = $item.Name
            $entry.Root = $item.Root
            $script:WebGrants[$entry.Name] = $entry
        }
    }
    Sync-BrowserShares
}
