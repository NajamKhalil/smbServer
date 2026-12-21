#Requires -Version 5.1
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
    Add-Type -Path (Join-Path $PSScriptRoot 'BrowserServer.cs') -ReferencedAssemblies 'System.Web.Extensions.dll'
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
    $list.Items.Clear()
    foreach ($share in @(Get-SmbShare | Where-Object { -not $_.Special } | Sort-Object Name)) {
        $item = New-Object System.Windows.Forms.ListViewItem($share.Name)
        $null = $item.SubItems.Add($share.Path)
        $null = $item.SubItems.Add($(if ($share.Description -eq $script:ShareMarker) { 'This app' } else { 'Windows / other' }))
        $item.Tag = $share.Name
        $null = $list.Items.Add($item)
    }
    $profiles = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)
    $network = ($profiles | ForEach-Object { "$($_.Name): $($_.NetworkCategory)" }) -join ' | '
    if (-not $network) { $network = 'No connected network detected' }
    $networkLabel.Text = $network
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
        Select-Object -ExpandProperty IPAddress)
    $addressLabel.Text = "PC: $env:COMPUTERNAME    IPv4: $($ips -join ', ')"
    $rule = Get-NetFirewallRule -Name $script:FirewallName -ErrorAction SilentlyContinue
    $firewallLabel.Text = if ($rule -and $rule.Enabled -eq 'True') {
        'App LAN firewall rule: enabled (Private networks, local subnet, TCP 445)'
    } else { 'App LAN firewall rule: disabled / not configured' }
    $status.Text = "$($list.Items.Count) shared folder(s). Ready."
    Sync-BrowserShares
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
    $status.Text = 'LAN access enabled. Create a share below.'
}

. (Join-Path $PSScriptRoot 'BrowserAccess.ps1')
. (Join-Path $PSScriptRoot 'SharingAccount.ps1')

$form = New-Object System.Windows.Forms.Form
$form.Text = 'SMB Share Manager'
$form.ClientSize = New-Object System.Drawing.Size(920, 790)
$form.MinimumSize = New-Object System.Drawing.Size(936, 829)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 247, 250)
$form.AutoScaleMode = 'Dpi'

$header = New-Object System.Windows.Forms.Panel
$header.SetBounds(0, 0, 920, 88)
$header.Anchor = 'Top, Left, Right'
$header.BackColor = [System.Drawing.Color]::FromArgb(25, 43, 68)
$form.Controls.Add($header)
$title = Add-Label $header 'SMB Share Manager' 24 14 850 34
$title.Font = New-Object System.Drawing.Font('Segoe UI', 20, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = [System.Drawing.Color]::White
$subtitle = Add-Label $header 'Share folders with devices on your local network.' 26 53 850
$subtitle.ForeColor = [System.Drawing.Color]::FromArgb(202, 219, 237)

$networkLabel = Add-Label $form '' 24 101 866 26
$addressLabel = Add-Label $form '' 24 128 866
$firewallLabel = Add-Label $form '' 24 154 866
$null = Add-Button $form 'Enable LAN access' 24 184 170 { Invoke-UiAction { Enable-LanSharing } }
$null = Add-Button $form 'Network settings' 204 184 160 {
    Invoke-UiAction { Start-Process 'ms-settings:network-status' }
}
$null = Add-Button $form 'Disable app firewall rule' 374 184 215 {
    Invoke-UiAction {
        Set-NetFirewallRule -Name $script:FirewallName -Enabled False
        Refresh-Shares
        $status.Text = 'App firewall rule disabled. Other Windows firewall rules may still allow SMB.'
    }
}
$null = Add-Button $form 'Browser access...' 599 184 180 {
    Invoke-UiAction { Show-BrowserAccess }
}

$create = New-Object System.Windows.Forms.GroupBox
$create.Text = 'Create a shared folder'
$create.SetBounds(24, 235, 872, 259)
$create.Anchor = 'Top, Left, Right'
$form.Controls.Add($create)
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
$null = Add-Label $create 'Share name' 16 72 115
$nameBox = Add-TextBox $create 140 70 250
$null = Add-Label $create 'Access' 416 72 70
$accessBox = New-Object System.Windows.Forms.ComboBox
$accessBox.SetBounds(490, 70, 240, 28)
$accessBox.DropDownStyle = 'DropDownList'
$accessBox.Items.AddRange(@('Read only', 'Read and write'))
$accessBox.SelectedIndex = 0
$create.Controls.Add($accessBox)
$null = Add-Label $create 'Windows account' 16 114 125
$accountBox = Add-TextBox $create 140 112 590 ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
$null = Add-Label $create 'Use PC\username or DOMAIN\username. Sign in remotely with that account and its password.' 140 147 710 26
$null = Add-Label $create 'Existing folder permissions also apply. A Windows Hello PIN is not an SMB password.' 140 174 710 26
$null = Add-Button $create 'Create share' 140 211 150 {
    Invoke-UiAction {
        $name = $nameBox.Text.Trim()
        if (-not (Test-ShareName $name)) { throw 'Use a share name of 1-80 characters without reserved symbols or a trailing $.' }
        $path = Get-ShareFolder $folderBox.Text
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
        [System.Windows.Forms.MessageBox]::Show($form,
            "Share created:`r`n\\$env:COMPUTERNAME\$name`r`n`r`nEnable LAN access if needed. Connect using $account and its password.`r`nThe account must also have access in the folder's Security permissions.",
            'Folder shared') | Out-Null
    }
}
$null = Add-Button $create 'Folder permissions...' 304 211 195 {
    Invoke-UiAction {
        $path = Get-ShareFolder $folderBox.Text
        # Shell namespace invocation handles spaces and special characters without a command string.
        $shell = New-Object -ComObject Shell.Application
        $shell.Namespace($path).Self.InvokeVerb('properties')
        $status.Text = 'Use the Security tab to review folder permissions.'
    }
}
$null = Add-Button $create 'Username / password...' 513 211 220 {
    Invoke-UiAction { Show-SharingAccount }
}

$null = Add-Label $form 'Shared folders' 24 510 850 27
$list = New-Object System.Windows.Forms.ListView
$list.SetBounds(24, 540, 872, 156)
$list.Anchor = 'Top, Bottom, Left, Right'
$list.View = 'Details'
$list.FullRowSelect = $true
$list.MultiSelect = $false
$list.HideSelection = $false
$list.GridLines = $true
$null = $list.Columns.Add('Share name', 185)
$null = $list.Columns.Add('Local folder', 505)
$null = $list.Columns.Add('Created by', 155)
$form.Controls.Add($list)

$buttons = @()
$buttons += Add-Button $form 'Refresh' 24 708 100 { Invoke-UiAction { Refresh-Shares } }
$buttons += Add-Button $form 'Copy network path' 134 708 170 {
    Invoke-UiAction {
        $share = Get-SelectedShare
        $path = "\\$env:COMPUTERNAME\$($share.Name)"
        [System.Windows.Forms.Clipboard]::SetText($path)
        $status.Text = "Copied $path"
    }
}
$buttons += Add-Button $form 'Access details' 314 708 140 {
    Invoke-UiAction {
        $share = Get-SelectedShare
        $entries = (Get-SmbShareAccess -Name $share.Name | ForEach-Object {
            "$($_.AccountName): $($_.AccessControlType) $($_.AccessRight)"
        }) -join "`r`n"
        [System.Windows.Forms.MessageBox]::Show($form,
            "\\$env:COMPUTERNAME\$($share.Name)`r`n$($share.Path)`r`n`r`n$entries`r`n`r`nSMB encryption required: $($share.EncryptData)`r`nFolder Security permissions also apply.",
            'Share access') | Out-Null
    }
}
$buttons += Add-Button $form 'Stop sharing' 464 708 140 {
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
}
$buttons += Add-Button $form 'How to connect' 614 708 160 {
    [System.Windows.Forms.MessageBox]::Show($form,
        "1. Connect both devices to the same trusted LAN.`r`n2. Set this PC's network to Private and click Enable LAN access.`r`n3. Create a share and copy its network path.`r`n4. On Windows, paste the path in File Explorer.`r`n   On macOS: Finder > Go > Connect to Server > smb://$env:COMPUTERNAME/ShareName`r`n   On phones: use a file manager with SMB 3 support.`r`n5. Enter the allowed Windows account and its password (not a PIN).`r`n`r`nIf the PC name does not resolve, replace it with the IPv4 address shown above. This PC must be awake. Windows may limit simultaneous connections.",
        'Connect from another device') | Out-Null
}
foreach ($button in $buttons) { $button.Anchor = 'Bottom, Left' }
$status = Add-Label $form 'Ready.' 24 755 872 26
$status.Anchor = 'Bottom, Left, Right'
$status.ForeColor = [System.Drawing.Color]::FromArgb(45, 87, 120)
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.SystemIcons]::Application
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
    $trayMenu.Dispose()
    $form.Dispose()
    $script:InstanceMutex.ReleaseMutex()
    $script:InstanceMutex.Dispose()
}
