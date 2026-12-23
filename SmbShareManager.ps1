#Requires -Version 5.1
# SMB Share Manager | SmbShareManager.ps1
# Author: Najam Khalil
# Run the desktop interface for managing SMB shares.

[CmdletBinding()]
param([switch]$Check, [switch]$StartMinimized)

$ErrorActionPreference = 'Stop'
$script:FirewallName = 'SmbShareManager-Private-LAN'
$script:ShareMarker = 'Created by SMB Share Manager'

function Test-ShareName([string]$Name) {
    return -not ([string]::IsNullOrWhiteSpace($Name) -or
        $Name.Length -gt 80 -or $Name -match '["/\\\[\]:;|=,+*?<>$]' -or
        $Name -match '^\s|\s$' -or $Name -in @('.', '..', 'ADMIN', 'IPC'))
}

function Get-ShareFolder([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Choose a folder first.' }
    $item = Get-Item -LiteralPath $Path
    if (-not $item.PSIsContainer -or $item.PSProvider.Name -ne 'FileSystem' -or
        $item.FullName -notmatch '^[A-Za-z]:\\') {
        throw 'Choose a folder on a local drive, not a network path.'
    }
    return $item.FullName
}

function Get-AccountSid([string]$Account) {
    if ([string]::IsNullOrWhiteSpace($Account)) { throw 'Enter a Windows account.' }
    $identity = New-Object System.Security.Principal.NTAccount($Account.Trim())
    return $identity.Translate([System.Security.Principal.SecurityIdentifier])
}

if ($Check) {
    foreach ($command in @('Get-SmbShare', 'New-SmbShare', 'Remove-SmbShare',
        'Get-SmbShareAccess', 'Get-NetConnectionProfile', 'New-NetFirewallRule',
        'Get-NetFirewallRule', 'Set-NetFirewallRule', 'Remove-NetFirewallRule')) {
        $null = Get-Command $command -ErrorAction Stop
    }
    foreach ($command in @('New-LocalUser', 'Get-LocalUser', 'Add-LocalGroupMember', 'Grant-SmbShareAccess')) {
        $null = Get-Command $command -ErrorAction Stop
    }
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -Path @((Join-Path $PSScriptRoot 'BrowserServer.cs'), (Join-Path $PSScriptRoot 'MediaIndex.cs')) -ReferencedAssemblies 'System.Web.Extensions.dll','System.IO.Compression.dll'
    if (-not (Test-ShareName 'Family Photos') -or (Test-ShareName 'bad\name') -or
        (Test-ShareName 'secret$') -or (Test-ShareName ' ')) {
        throw 'Share-name validation failed.'
    }
    $null = Get-ShareFolder $PSScriptRoot
    $null = Get-AccountSid ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
    Write-Output 'OK: Windows Forms, SMB/firewall commands, folder/account resolution, and name validation.'
    exit 0
}

$principal = New-Object System.Security.Principal.WindowsPrincipal(
    [System.Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        $arguments = '-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        if ($StartMinimized) { $arguments += ' -StartMinimized' }
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -Verb RunAs -ArgumentList $arguments | Out-Null
        exit 0
    } catch {
        Write-Host "Administrator access is needed to manage Windows shares. $($_.Exception.Message)"
        exit 1
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:InstanceMutex = New-Object System.Threading.Mutex($false, 'Local\SmbShareManager-Desktop')
try { $ownsMutex = $script:InstanceMutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }
if (-not $ownsMutex) {
    if (-not $StartMinimized) {
        [System.Windows.Forms.MessageBox]::Show(
            'SMB Share Manager is already running. Open it from its system tray icon.',
            'SMB Share Manager') | Out-Null
    }
    $script:InstanceMutex.Dispose()
    exit 0
}

function Show-Error([string]$Message) {
    [System.Windows.Forms.MessageBox]::Show($form, $Message, 'SMB Share Manager',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
}

function Invoke-UiAction([scriptblock]$Action) {
    $form.UseWaitCursor = $true
    try { & $Action }
    catch { Show-Error $_.Exception.Message }
    finally { $form.UseWaitCursor = $false }
}

function Add-Label($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width = 700, [int]$Height = 24) {
    $control = New-Object System.Windows.Forms.Label
    $control.Text = $Text
    $control.SetBounds($X, $Y, $Width, $Height)
    $Parent.Controls.Add($control)
    return $control
}

function Add-Button($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width, [scriptblock]$Action) {
    $control = New-Object System.Windows.Forms.Button
    $control.Text = $Text
    $control.SetBounds($X, $Y, $Width, 34)
    $control.FlatStyle = 'System'
    $control.Add_Click($Action)
    $Parent.Controls.Add($control)
    return $control
}

function Add-TextBox($Parent, [int]$X, [int]$Y, [int]$Width, [string]$Text = '') {
    $control = New-Object System.Windows.Forms.TextBox
    $control.SetBounds($X, $Y, $Width, 28)
    $control.Text = $Text
    $Parent.Controls.Add($control)
    return $control
}

function Refresh-Shares {
    $selectedName = if ($list.SelectedItems.Count) { [string]$list.SelectedItems[0].Tag } else { $null }
    Sync-BrowserShares
    $list.Items.Clear()
    foreach ($share in @(Get-SmbShare | Where-Object { -not $_.Special } | Sort-Object Name)) {
        $item = New-Object System.Windows.Forms.ListViewItem($share.Name)
        $null = $item.SubItems.Add($share.Path)
        $rules = @(Get-SmbShareAccess -Name $share.Name)
        $access = if (-not $rules.Count) { 'No allowed accounts' }
            elseif (@($rules | Where-Object AccessControlType -eq 'Deny').Count) { 'Custom (see access)' }
            elseif (@($rules | Select-Object -ExpandProperty AccessRight -Unique).Count -gt 1) { 'Mixed (see access)' }
            elseif (@($rules | Where-Object { $_.AccessRight -in @('Change', 'Full') }).Count) { 'Read and write' }
            else { 'Read only' }
        $null = $item.SubItems.Add($access)
        $null = $item.SubItems.Add($(if ($script:WebGrants.ContainsKey($share.Name)) { 'Enabled' } else { 'Off' }))
        $item.Tag = $share.Name
        $null = $list.Items.Add($item)
        if ($share.Name -eq $selectedName) { $item.Selected = $true }
    }
    $profiles = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
        Select-Object -ExpandProperty IPAddress)
    $addressLabel.Text = "PC: $env:COMPUTERNAME    IPv4: $($ips -join ', ')"
    $rule = Get-NetFirewallRule -Name $script:FirewallName -ErrorAction SilentlyContinue
    $ready = $rule -and $rule.Enabled -eq 'True' -and @($profiles | Where-Object NetworkCategory -eq 'Private').Count -gt 0
    $networkLabel.Text = if ($ready) { 'LAN sharing is enabled on your private network' } else { 'LAN setup needed - connect to a private network, then enable LAN access' }
    $networkLabel.ForeColor = if ($ready) { [Drawing.Color]::DarkGreen } else { [Drawing.Color]::DarkGoldenrod }
    $enableLan.Visible = -not $ready
    $emptyLabel.Visible = $list.Items.Count -eq 0
    $status.Text = "$($list.Items.Count) shared folder(s). Ready."
    Update-SelectionActions
}

function Get-SelectedShare {
    if ($list.SelectedItems.Count -eq 0) { throw 'Select a shared folder first.' }
    return Get-SmbShare -Name ([string]$list.SelectedItems[0].Tag)
}

function Enable-LanSharing {
    $private = @(Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq 'Private' })
    if ($private.Count -eq 0) {
        throw 'Set your trusted home network to Private in Windows network settings, then try again.'
    }
    $service = Get-Service LanmanServer
    if ($service.Status -ne 'Running') { Start-Service LanmanServer }
    $rule = Get-NetFirewallRule -Name $script:FirewallName -ErrorAction SilentlyContinue
    if ($rule) {
        # Recreate only this application's rule so its scope stays predictable.
        Remove-NetFirewallRule -Name $script:FirewallName
    }
    New-NetFirewallRule -Name $script:FirewallName -DisplayName 'SMB Share Manager - Private LAN' `
        -Direction Inbound -Action Allow -Enabled True -Profile Private `
        -Protocol TCP -LocalPort 445 -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block | Out-Null
    Refresh-Shares
    $status.Text = 'LAN access enabled. Choose Share folder to get started.'
}

. (Join-Path $PSScriptRoot 'BrowserAccess.ps1')
. (Join-Path $PSScriptRoot 'SharingAccount.ps1')

$form = New-Object System.Windows.Forms.Form
$form.Text = 'SMB Share Manager'
$iconPath = Join-Path $PSScriptRoot 'SmbShareManager.ico'
$windowIcon = [System.Drawing.Icon]::new($iconPath, [System.Windows.Forms.SystemInformation]::IconSize)
$form.Icon = $windowIcon
$form.ClientSize = New-Object System.Drawing.Size(920, 640)
$form.MinimumSize = New-Object System.Drawing.Size(936, 679)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 247, 250)
$form.AutoScaleMode = 'Dpi'

$header = New-Object System.Windows.Forms.Panel
$header.SetBounds(0, 0, 920, 88)
$header.Anchor = 'Top, Left, Right'
$header.BackColor = [System.Drawing.Color]::FromArgb(25, 43, 68)
$form.Controls.Add($header)
$title = Add-Label $header 'SMB Share Manager' 24 14 650 34
$title.Font = New-Object System.Drawing.Font('Segoe UI', 20, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = [System.Drawing.Color]::White
$subtitle = Add-Label $header 'Share folders with devices on your local network.' 26 53 650
$subtitle.ForeColor = [System.Drawing.Color]::FromArgb(202, 219, 237)

$settingsMenu = New-Object Windows.Forms.ContextMenuStrip
$null = $settingsMenu.Items.Add('Windows network settings', $null, { Invoke-UiAction { Start-Process 'ms-settings:network-status' } })
$null = $settingsMenu.Items.Add('Browser settings and certificate', $null, { Invoke-UiAction { Show-BrowserAccess; Refresh-Shares } })
$null = $settingsMenu.Items.Add('Disable app LAN firewall rule', $null, { Invoke-UiAction {
    Set-NetFirewallRule -Name $script:FirewallName -Enabled False
    Refresh-Shares
} })
$settingsButton = Add-Button $header 'Settings' 766 27 130 { $settingsMenu.Show($settingsButton, 0, $settingsButton.Height) }
$settingsButton.Anchor = 'Top, Right'
$networkLabel = Add-Label $form '' 24 104 670 26
$addressLabel = Add-Label $form '' 24 134 670
$enableLan = Add-Button $form 'Enable LAN access' 716 109 180 { Invoke-UiAction { Enable-LanSharing } }
$enableLan.Anchor = 'Top, Right'

function Show-ShareFolder {
$shareDialog = New-Object Windows.Forms.Form
$shareDialog.Text = 'Share a folder'
$shareDialog.ClientSize = New-Object Drawing.Size(900, 375)
$shareDialog.FormBorderStyle = 'FixedDialog'
$shareDialog.MaximizeBox = $false
$shareDialog.MinimizeBox = $false
$shareDialog.StartPosition = 'CenterParent'
$shareDialog.Font = $form.Font
$create = New-Object System.Windows.Forms.GroupBox
$create.Text = 'Choose a folder and who can use it'
$create.SetBounds(14, 14, 872, 290)
$shareDialog.Controls.Add($create)
$null = Add-Label $create 'Folder' 16 30 115
$folderBox = Add-TextBox $create 140 28 590
$null = Add-Button $create 'Browse...' 740 25 112 {
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Choose a local folder to share'
    try {
        if ($dialog.ShowDialog($form) -eq 'OK') {
            $folderBox.Text = $dialog.SelectedPath
            if (-not $nameBox.Text) { $nameBox.Text = Split-Path $dialog.SelectedPath -Leaf }
        }
    } finally { $dialog.Dispose() }
}
$nameLabel = Add-Label $create 'Share name' 16 72 115
$nameBox = Add-TextBox $create 140 70 250
$nameLabel.Visible = $nameBox.Visible = $false
$advanced = New-Object Windows.Forms.CheckBox
$advanced.Text = 'Edit share name'
$advanced.SetBounds(16, 248, 220, 28)
$create.Controls.Add($advanced)
$advanced.Add_CheckedChanged({ $nameLabel.Visible = $nameBox.Visible = $advanced.Checked })
$null = Add-Label $create 'Access' 416 72 70
$accessBox = New-Object System.Windows.Forms.ComboBox
$accessBox.SetBounds(490, 70, 240, 28)
$accessBox.DropDownStyle = 'DropDownList'
$accessBox.Items.AddRange(@('Read only', 'Read and write'))
$accessBox.SelectedIndex = 0
$create.Controls.Add($accessBox)
$null = Add-Label $create 'Windows account' 16 114 125
$accountBox = Add-TextBox $create 140 112 590 ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
$null = Add-Label $create 'This account will use its Windows password to open the folder on other devices.' 140 150 710 26
$shareError = Add-Label $shareDialog '' 20 309 640 55
$shareError.ForeColor = [Drawing.Color]::Firebrick
$createButton = Add-Button $create 'Share folder' 140 205 150 {
    try {
        $path = Get-ShareFolder $folderBox.Text
        if (-not $nameBox.Text.Trim()) { $nameBox.Text = Split-Path $path -Leaf }
        $name = $nameBox.Text.Trim()
        if (-not (Test-ShareName $name)) { throw 'Use a share name of 1-80 characters without reserved symbols or a trailing $.' }
        $sid = Get-AccountSid $accountBox.Text
        $account = $sid.Translate([System.Security.Principal.NTAccount]).Value
        if (Get-SmbShare -Name $name -ErrorAction SilentlyContinue) {
            throw "A share named '$name' already exists. Choose a different name."
        }
        $parameters = @{
            Name = $name
            Path = $path
            Description = $script:ShareMarker
            FolderEnumerationMode = 'AccessBased'
            CachingMode = 'None'
            EncryptData = $true
        }
        if ($accessBox.SelectedIndex -eq 0) { $parameters.ReadAccess = @($account) }
        else { $parameters.ChangeAccess = @($account) }
        New-SmbShare @parameters | Out-Null
        Refresh-Shares
        $status.Text = "Shared: \\$env:COMPUTERNAME\$name"
        foreach ($row in $list.Items) { $row.Selected = [string]$row.Tag -eq $name }
        $shareDialog.Close()
    } catch { $shareError.Text = $_.Exception.Message }
}
$null = Add-Button $create 'Folder permissions...' 304 205 195 {
    Invoke-UiAction {
        $path = Get-ShareFolder $folderBox.Text
        # Shell namespace invocation handles spaces and special characters without a command string.
        $shell = New-Object -ComObject Shell.Application
        $shell.Namespace($path).Self.InvokeVerb('properties')
        $status.Text = 'Use the Security tab to review folder permissions.'
    }
}
$null = Add-Button $create 'Choose / create account...' 513 205 220 {
    Invoke-UiAction { Show-SharingAccount }
}
$null = Add-Button $create 'Account help' 620 245 160 {
    [Windows.Forms.MessageBox]::Show($shareDialog,
        'Use PC\username or DOMAIN\username. Other devices need the Windows password, not a Windows Hello PIN. Existing folder permissions also apply.',
        'Choosing an account') | Out-Null
}
$cancel = Add-Button $shareDialog 'Cancel' 756 324 120 { $shareDialog.Close() }
$cancel.DialogResult = 'Cancel'
$shareDialog.CancelButton = $cancel
$shareDialog.AcceptButton = $createButton
try { $null = $shareDialog.ShowDialog($form) } finally { $shareDialog.Dispose() }
}

function Show-ManageAccess {
    $share = Get-SelectedShare
    $accessDialog = New-Object Windows.Forms.Form
    $accessDialog.Text = 'Manage access - ' + $share.Name
    $accessDialog.ClientSize = New-Object Drawing.Size(720, 460)
    $accessDialog.FormBorderStyle = 'FixedDialog'
    $accessDialog.MaximizeBox = $false
    $accessDialog.MinimizeBox = $false
    $accessDialog.StartPosition = 'CenterParent'
    $accessDialog.Font = $form.Font
    $null = Add-Label $accessDialog 'Who can open this folder' 20 20 680
    $accessDetails = Add-TextBox $accessDialog 20 52 680
    $accessDetails.Multiline = $true
    $accessDetails.ReadOnly = $true
    $accessDetails.Height = 130
    $accessDetails.ScrollBars = 'Vertical'
    $accessDetails.Text = (Get-SmbShareAccess -Name $share.Name | ForEach-Object {
        $right = switch ([string]$_.AccessRight) { 'Read' { 'Read only' }; 'Change' { 'Read and write' }; 'Full' { 'Full control' }; default { [string]$_.AccessRight } }
        "$($_.AccountName) - $($_.AccessControlType): $right"
    }) -join "`r`n"
    # Account setup uses these controls in the calling dialog's scope.
    $folderBox = New-Object Windows.Forms.TextBox
    $folderBox.Text = $share.Path
    $accountBox = Add-TextBox $accessDialog 20 218 410 ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
    $null = Add-Label $accessDialog 'Account to add or update' 20 190 400
    $accessBox = New-Object Windows.Forms.ComboBox
    $accessBox.SetBounds(450, 218, 250, 28)
    $accessBox.DropDownStyle = 'DropDownList'
    $accessBox.Items.AddRange(@('Read only', 'Read and write'))
    $accessBox.SelectedIndex = 0
    $accessDialog.Controls.Add($accessBox)
    $null = Add-Button $accessDialog 'Set up account access...' 20 258 250 {
        Show-SharingAccount -ForShare
        $accessDetails.Text = (Get-SmbShareAccess -Name $share.Name | ForEach-Object {
            "$($_.AccountName) - $($_.AccessControlType): $($_.AccessRight)"
        }) -join "`r`n"
    }
    $null = Add-Button $accessDialog 'Windows folder permissions...' 290 258 285 { Invoke-UiAction {
        $shell = New-Object -ComObject Shell.Application
        $shell.Namespace($share.Path).Self.InvokeVerb('properties')
    } }
    $browserEnabled = New-Object Windows.Forms.CheckBox
    $browserEnabled.Text = 'Allow browser access to this folder'
    $browserEnabled.SetBounds(20, 308, 650, 28)
    $browserEnabled.Checked = $script:WebGrants.ContainsKey($share.Name)
    $accessDialog.Controls.Add($browserEnabled)
    $null = Add-Label $accessDialog 'Uses the same accounts above. Windows folder permissions also apply.' 20 342 680
    $accessError = Add-Label $accessDialog '' 20 375 440 65
    $accessError.ForeColor = [Drawing.Color]::Firebrick
    $saveAccess = Add-Button $accessDialog 'Save' 470 400 110 {
        try {
            Set-ShareBrowserAccess $share.Name $browserEnabled.Checked
            Refresh-Shares
            $accessDialog.Close()
        } catch { $accessError.Text = $_.Exception.Message }
    }
    $closeAccess = Add-Button $accessDialog 'Close' 590 400 110 { $accessDialog.Close() }
    $closeAccess.DialogResult = 'Cancel'
    $accessDialog.CancelButton = $closeAccess
    try { $null = $accessDialog.ShowDialog($form) }
    finally { $folderBox.Dispose(); $accessDialog.Dispose() }
}

$null = Add-Label $form 'Shared folders' 24 192 400 27
$shareButton = Add-Button $form '+ Share folder' 716 182 180 { Show-ShareFolder }
$shareButton.Anchor = 'Top, Right'
$shareButton.FlatStyle = 'Flat'
$shareButton.BackColor = [Drawing.Color]::FromArgb(23, 92, 211)
$shareButton.ForeColor = [Drawing.Color]::White
$refreshButton = Add-Button $form 'Refresh' 596 182 110 { Invoke-UiAction { Refresh-Shares } }
$refreshButton.Anchor = 'Top, Right'
$list = New-Object System.Windows.Forms.ListView
$list.SetBounds(24, 230, 872, 310)
$list.Anchor = 'Top, Bottom, Left, Right'
$list.View = 'Details'
$list.FullRowSelect = $true
$list.MultiSelect = $false
$list.HideSelection = $false
$list.GridLines = $false
$null = $list.Columns.Add('Folder', 185)
$null = $list.Columns.Add('Location on this PC', 390)
$null = $list.Columns.Add('Access', 170)
$null = $list.Columns.Add('Browser', 100)
$form.Controls.Add($list)
$emptyLabel = Add-Label $list 'No shared folders yet. Choose + Share folder to get started.' 30 65 760 40
$emptyLabel.ForeColor = [Drawing.Color]::SlateGray

$buttons = @()
$openFolder = Add-Button $form 'Open folder' 24 554 140 { Invoke-UiAction { Start-Process explorer.exe -ArgumentList ('"{0}"' -f (Get-SelectedShare).Path) } }
$copyMenu = New-Object Windows.Forms.ContextMenuStrip
$null = $copyMenu.Items.Add('Windows network path', $null, {
    Invoke-UiAction {
        $share = Get-SelectedShare
        $path = "\\$env:COMPUTERNAME\$($share.Name)"
        [System.Windows.Forms.Clipboard]::SetText($path)
        $status.Text = "Copied $path"
    }
})
$browserCopy = $copyMenu.Items.Add('Browser link', $null, { Invoke-UiAction {
    [Windows.Forms.Clipboard]::SetText((Get-BrowserUrl (Get-SelectedShare).Name))
    $status.Text = 'Browser link copied.'
} })
$copyButton = Add-Button $form 'Copy link...' 174 554 140 { $copyMenu.Show($copyButton, 0, $copyButton.Height) }
$manageButton = Add-Button $form 'Manage access' 324 554 160 { Invoke-UiAction { Show-ManageAccess } }
$moreMenu = New-Object Windows.Forms.ContextMenuStrip
$null = $moreMenu.Items.Add('Stop sharing (keep files)', $null, {
    Invoke-UiAction {
        $share = Get-SelectedShare
        $answer = [System.Windows.Forms.MessageBox]::Show($form,
            "Stop sharing '$($share.Name)'? Connected users will lose access. The folder and its files will not be deleted.",
            'Stop sharing', [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($answer -eq 'Yes') {
            Remove-SmbShare -Name $share.Name -Force
            if ($script:WebGrants.ContainsKey($share.Name)) {
                $script:WebGrants.Remove($share.Name)
                Sync-BrowserShares
                Save-BrowserConfig
            }
            Refresh-Shares
            $status.Text = "Stopped sharing '$($share.Name)'. Files kept."
        }
    }
})
$moreButton = Add-Button $form 'More...' 494 554 100 { $moreMenu.Show($moreButton, 0, $moreButton.Height) }
$buttons = @($openFolder, $copyButton, $manageButton, $moreButton)
$helpButton = Add-Button $form 'How to connect' 716 554 180 {
    [System.Windows.Forms.MessageBox]::Show($form,
        "1. Connect both devices to the same trusted LAN.`r`n2. Set this PC's network to Private and click Enable LAN access.`r`n3. Create a share and copy its network path.`r`n4. On Windows, paste the path in File Explorer.`r`n   On macOS: Finder > Go > Connect to Server > smb://$env:COMPUTERNAME/ShareName`r`n   On phones: use a file manager with SMB 3 support.`r`n5. Enter the allowed Windows account and its password (not a PIN).`r`n`r`nIf the PC name does not resolve, replace it with the IPv4 address shown above. This PC must be awake. Windows may limit simultaneous connections.",
        'Connect from another device') | Out-Null
}
foreach ($button in $buttons) { $button.Anchor = 'Bottom, Left' }
$helpButton.Anchor = 'Bottom, Right'
function Update-SelectionActions {
    foreach ($button in $buttons) { $button.Enabled = $list.SelectedItems.Count -gt 0 }
    $browserCopy.Enabled = $list.SelectedItems.Count -gt 0 -and $script:WebGrants.ContainsKey([string]$list.SelectedItems[0].Tag)
}
$list.Add_SelectedIndexChanged({ Update-SelectionActions })
$list.Add_DoubleClick({ if ($openFolder.Enabled) { $openFolder.PerformClick() } })
Update-SelectionActions
$status = Add-Label $form 'Choose Share folder to get started.' 24 606 872 26
$status.Anchor = 'Bottom, Left, Right'
$status.ForeColor = [System.Drawing.Color]::FromArgb(45, 87, 120)
$tray = New-Object System.Windows.Forms.NotifyIcon
$trayIcon = [System.Drawing.Icon]::new($iconPath, [System.Windows.Forms.SystemInformation]::SmallIconSize)
$tray.Icon = $trayIcon
$tray.Text = 'SMB Share Manager'
$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$openItem = $trayMenu.Items.Add('Open SMB Share Manager')
$openItem.Add_Click({
    $form.Show()
    $form.WindowState = 'Normal'
    $form.Activate()
})
$startupItem = New-Object System.Windows.Forms.ToolStripMenuItem('Start at sign-in')
$null = $trayMenu.Items.Add($startupItem)
$startupItem.Add_Click({
    Invoke-UiAction {
        $task = Get-ScheduledTask -TaskName 'SmbShareManager-Logon' -ErrorAction Stop
        if ($task.State -eq 'Disabled') {
            Enable-ScheduledTask -TaskName 'SmbShareManager-Logon' | Out-Null
        } else {
            Disable-ScheduledTask -TaskName 'SmbShareManager-Logon' | Out-Null
        }
    }
})
$trayMenu.Add_Opening({
    $task = Get-ScheduledTask -TaskName 'SmbShareManager-Logon' -ErrorAction SilentlyContinue
    $startupItem.Enabled = $null -ne $task
    $startupItem.Checked = $null -ne $task -and $task.State -ne 'Disabled'
})
$null = $trayMenu.Items.Add('-')
$exitItem = $trayMenu.Items.Add('Exit')
$script:ExitRequested = $false
$exitItem.Add_Click({ $script:ExitRequested = $true; $form.Close() })
$tray.ContextMenuStrip = $trayMenu
$tray.Add_DoubleClick({ $openItem.PerformClick() })
$tray.Visible = $true
$form.Add_Resize({
    if ($form.WindowState -eq 'Minimized') { $form.Hide() }
})
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if (-not $script:ExitRequested -and $eventArgs.CloseReason -eq 'UserClosing') {
        $eventArgs.Cancel = $true
        $form.Hide()
        $tray.ShowBalloonTip(2500, 'SMB Share Manager',
            'Still running in the system tray. Right-click the icon to open or exit.',
            [System.Windows.Forms.ToolTipIcon]::Info)
    }
})
$form.Add_Shown({
    if ($StartMinimized) { $form.Hide() }
    Invoke-UiAction { Refresh-Shares }
    Invoke-UiAction { Initialize-BrowserAccess }
    Invoke-UiAction { Refresh-Shares }
})
$webTimer = New-Object Windows.Forms.Timer
$webTimer.Interval = 30000
$webTimer.Add_Tick({
    try { Sync-BrowserShares }
    catch { $status.Text = "Browser access: $($_.Exception.Message)" }
})
$webTimer.Start()
if ($StartMinimized) {
    $form.WindowState = 'Minimized'
    $form.ShowInTaskbar = $false
    $openItem.Add_Click({ $form.ShowInTaskbar = $true })
}
try { [System.Windows.Forms.Application]::Run($form) }
finally {
    $webTimer.Stop()
    $webTimer.Dispose()
    if ($script:WebServer) { $script:WebServer.Dispose(); $script:WebServer = $null; Stop-BrowserRedirect }
    $tray.Visible = $false
    $tray.Dispose()
    $trayIcon.Dispose()
    $trayMenu.Dispose()
    $settingsMenu.Dispose()
    $copyMenu.Dispose()
    $moreMenu.Dispose()
    $form.Dispose()
    $windowIcon.Dispose()
    $script:InstanceMutex.ReleaseMutex()
    $script:InstanceMutex.Dispose()
}
