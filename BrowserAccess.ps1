$script:WebServer = $null
$script:WebGrants = @{}
$script:WebPort = 8443
$script:WebFirewall = 'SmbShareManager-Browser-Private-LAN'
$script:WebConfigDirectory = Join-Path $env:ProgramData 'SMB Share Manager'
$script:WebConfig = Join-Path $script:WebConfigDirectory 'browser.json'
Add-Type -Path (Join-Path $PSScriptRoot 'BrowserServer.cs')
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
        @{ Name = $_.Name; Token = $_.Token; Root = $_.Root; AccountSid = $_.AccountSid }
    })
    $temporary = Join-Path $script:WebConfigDirectory ([guid]::NewGuid().ToString() + '.tmp')
    try {
        ConvertTo-Json -InputObject $entries | Set-Content -LiteralPath $temporary -Encoding UTF8
        Move-Item -LiteralPath $temporary -Destination $script:WebConfig -Force
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Sync-BrowserShares {
    $active = @()
    $changed = $false
    foreach ($entry in @($script:WebGrants.Values)) {
        $share = Get-SmbShare -Name $entry.Name -ErrorAction SilentlyContinue
        # A share recreated with a different folder must not inherit a browser link.
        if ($share -and -not $share.Special -and $share.Path -eq $entry.Root -and
            (Test-BrowserShareAccount $share.Name $entry.AccountSid)) { $active += $entry }
        else {
            $script:WebGrants.Remove($entry.Name)
            $changed = $true
        }
    }
    if ($active.Count -gt 0) {
        if (-not $script:WebServer) {
            $null = Initialize-BrowserTls
            $server = New-Object WebFolderServer
            try { $server.Start($script:WebPort) }
            catch { $server.Dispose(); throw "Browser server could not start on port $($script:WebPort). $($_.Exception.Message)" }
            $script:WebServer = $server
        }
        $script:WebServer.Update([BrowserGrant[]]$active)
    } elseif ($script:WebServer) {
        $script:WebServer.Dispose()
        $script:WebServer = $null
    }
    if ($changed) { Save-BrowserConfig }
}

function Get-BrowserUrl([string]$Name) {
    $entry = $script:WebGrants[$Name]
    if (-not $entry) { throw 'Enable browser access for this folder first.' }
    $privateIndexes = @(Get-NetConnectionProfile | Where-Object NetworkCategory -eq 'Private' |
        Select-Object -ExpandProperty InterfaceIndex)
    $ip = Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
        $_.InterfaceIndex -in $privateIndexes -and $_.IPAddress -notmatch '^(127\.|169\.254\.)'
    } | Select-Object -First 1 -ExpandProperty IPAddress
    if (-not $ip) { throw 'Connect this PC to a Private network first.' }
    return "https://${ip}:$($script:WebPort)/$($entry.Token)/"
}

function Test-BrowserShareAccount([string]$Name, [string]$Sid) {
    if (-not $Sid) { return $false }
    $allowed = $false
    foreach ($access in @(Get-SmbShareAccess -Name $Name)) {
        # Browser access is limited to a directly granted individual account.
        # Deny entries make browser access unavailable rather than guessing group membership.
        if ($access.AccessControlType -eq 'Deny') { return $false }
        try { $entrySid = (Get-AccountSid $access.AccountName).Value } catch { continue }
        if ($entrySid -eq $Sid -and $access.AccessControlType -eq 'Allow') { $allowed = $true }
    }
    return $allowed
}

function Show-BrowserAccess {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'Browser access'
    $dialog.ClientSize = New-Object Drawing.Size(740, 420)
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.StartPosition = 'CenterParent'
    $dialog.Font = $form.Font
    $null = Add-Label $dialog 'Browse and download shared folders from any LAN device.' 20 20 700
    $null = Add-Label $dialog 'Sign in with the allowed Windows username and password over HTTPS.' 20 53 700
    $null = Add-Label $dialog 'Trust this PC''s exported certificate on your devices before entering credentials.' 20 77 700
    $choices = New-Object Windows.Forms.ComboBox
    $choices.SetBounds(20, 118, 700, 28)
    $choices.DropDownStyle = 'DropDownList'
    foreach ($share in @(Get-SmbShare | Where-Object { -not $_.Special } | Sort-Object Name)) {
        $null = $choices.Items.Add($share.Name)
    }
    $dialog.Controls.Add($choices)
    $null = Add-Label $dialog 'Allowed account' 20 163 145
    $browserAccount = Add-TextBox $dialog 170 160 550 $accountBox.Text
    $urlBox = Add-TextBox $dialog 20 210 700
    $urlBox.ReadOnly = $true
    $choices.Add_SelectedIndexChanged({
        if ($script:WebGrants.ContainsKey([string]$choices.SelectedItem)) {
            try {
                $savedSid = New-Object Security.Principal.SecurityIdentifier($script:WebGrants[[string]$choices.SelectedItem].AccountSid)
                $browserAccount.Text = $savedSid.Translate([Security.Principal.NTAccount]).Value
            } catch { $browserAccount.Text = $accountBox.Text }
            try { $urlBox.Text = Get-BrowserUrl ([string]$choices.SelectedItem) }
            catch { $urlBox.Text = 'Enabled; connect to a Private network to copy its URL.' }
        } else { $urlBox.Text = 'Browser access is not enabled for this folder.' }
    })
    if ($choices.Items.Count -gt 0) { $choices.SelectedIndex = 0 }
    $null = Add-Button $dialog 'Enable / copy link' 20 260 190 {
        Invoke-UiAction {
            if (-not $choices.SelectedItem) { throw 'Create an SMB share first.' }
            $name = [string]$choices.SelectedItem
            if (-not @(Get-NetConnectionProfile | Where-Object NetworkCategory -eq 'Private').Count) {
                throw 'Set your trusted LAN to Private first.'
            }
            $share = Get-SmbShare -Name $name
            $sid = (Get-AccountSid $browserAccount.Text).Value
            if (-not (Test-BrowserShareAccount $name $sid)) {
                throw 'Grant this account access to the SMB share first. Browser access requires a direct Allow entry and no Deny entries.'
            }
            if (-not $script:WebGrants.ContainsKey($name)) {
                $null = [WebFolderServer]::Resolve($share.Path, [string[]]@())
                $bytes = New-Object byte[] 32
                $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
                try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
                $entry = New-Object BrowserGrant
                $entry.Name = $name
                $entry.Root = $share.Path
                $entry.Token = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
                $script:WebGrants[$name] = $entry
            }
            $script:WebGrants[$name].AccountSid = $sid
            Sync-BrowserShares
            if (Get-NetFirewallRule -Name $script:WebFirewall -ErrorAction SilentlyContinue) {
                Remove-NetFirewallRule -Name $script:WebFirewall
            }
            New-NetFirewallRule -Name $script:WebFirewall -DisplayName 'SMB Share Manager - Browser Private LAN' `
                -Direction Inbound -Action Allow -Profile Private -Protocol TCP -LocalPort $script:WebPort `
                -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block | Out-Null
            Save-BrowserConfig
            $urlBox.Text = Get-BrowserUrl $name
            [Windows.Forms.Clipboard]::SetText($urlBox.Text)
            $status.Text = 'Browser link copied. Keep the app running in the tray for web access.'
        }
    }
    $null = Add-Button $dialog 'Disable / revoke link' 225 260 190 {
        Invoke-UiAction {
            if (-not $choices.SelectedItem) { throw 'Select a folder first.' }
            $script:WebGrants.Remove([string]$choices.SelectedItem)
            Sync-BrowserShares
            Save-BrowserConfig
            $urlBox.Text = 'Browser access disabled. The previous link is revoked.'
        }
    }
    $null = Add-Button $dialog 'Export HTTPS certificate' 430 260 270 {
        Invoke-UiAction { Export-BrowserCertificate }
    }
    $null = Add-Label $dialog 'Port 8443 · Read-only · Windows account and NTFS permissions apply.' 20 320 700 28
    $null = Add-Label $dialog 'Keep the app running in the tray. No passwords are stored in app settings.' 20 350 700 28
    try { $null = $dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}

function Initialize-BrowserAccess {
    $migrated = $false
    if (Test-Path -LiteralPath $script:WebConfig) {
        $entries = @(Get-Content -LiteralPath $script:WebConfig -Raw | ConvertFrom-Json)
        foreach ($item in $entries) {
            # Old HTTP bearer links are never restored without an assigned Windows account.
            if (-not $item.AccountSid) { $migrated = $true; continue }
            if ($item.Token -notmatch '^[A-Za-z0-9_-]{43}$' -or -not $item.Name -or -not $item.Root) {
                throw 'Invalid saved browser configuration.'
            }
            $entry = New-Object BrowserGrant
            $entry.Name = $item.Name
            $entry.Root = $item.Root
            $entry.Token = $item.Token
            $entry.AccountSid = $item.AccountSid
            $script:WebGrants[$entry.Name] = $entry
        }
    }
    if ($migrated) { Save-BrowserConfig }
    Sync-BrowserShares
}
