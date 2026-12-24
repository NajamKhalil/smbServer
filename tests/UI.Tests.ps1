# SMB Share Manager | UI.Tests.ps1
# Author: Najam Khalil
# Check the desktop forms without changing system settings.

# Construct the actual forms without elevating, showing windows, or changing accounts.
#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = Get-Content -LiteralPath (Join-Path $root 'SmbShareManager.ps1') -Raw
$start = $source.IndexOf('$principal = New-Object')
$end = $source.IndexOf('Add-Type -AssemblyName System.Windows.Forms', $start)
$source = $source.Remove($start, $end - $start)
$source = $source.Replace('$PSScriptRoot', ("'" + $root.Replace("'", "''") + "'"))
$source = $source.Replace('Local\SmbShareManager-Desktop', ('Local\SmbShareManager-Test-' + [guid]::NewGuid()))
$verification = @'
if (-not $tray.Visible -or $tray.Icon -ne $trayIcon -or $trayIcon.Handle -eq [IntPtr]::Zero) { throw 'Tray icon is not loaded.' }
if ($form.Icon -ne $windowIcon -or $windowIcon.Handle -eq [IntPtr]::Zero) { throw 'Window icon is not loaded.' }
function Get-SmbShare { [pscustomobject]@{ Name = 'Test share'; Path = $root; Special = $false } }
function Get-SmbShareAccess { [pscustomobject]@{ AccountName = 'DEMO\reader'; AccessControlType = 'Allow'; AccessRight = 'Read' } }
function Get-NetConnectionProfile { [pscustomobject]@{ Name = 'Test network'; InterfaceAlias = 'Ethernet'; InterfaceIndex = 1; NetworkCategory = 'Private' } }
function Get-NetAdapter { [pscustomobject]@{ Name = 'Ethernet'; InterfaceIndex = 1; PhysicalMediaType = '802.3'; MediaType = '802.3'; InterfaceDescription = 'Test adapter' } }
function Get-NetIPAddress { [pscustomobject]@{ IPAddress = '192.0.2.1'; InterfaceIndex = 1 } }
function Get-NetFirewallRule { [pscustomobject]@{ Enabled = 'True' } }
function Sync-BrowserShares {}
$script:NetworkBackup = Join-Path $env:TEMP ('smb-network-ui-' + [guid]::NewGuid() + '.json')
if ($settingsMenu.Items[0].Text -ne 'Configure Network Automatically...' -or $enableLan.Text -ne 'Configure network') { throw 'Network configuration entry points missing.' }
if ($list.Columns.Count -ne 4 -or $list.Height -lt 300 -or $manageButton.Enabled) { throw 'Simplified main layout or initial selection state incorrect.' }
$null = $form.Handle
$null = $list.Handle
Refresh-Shares
if ($list.Items.Count -ne 1 -or $list.Items[0].SubItems[2].Text -ne 'Read only' -or $list.Items[0].SubItems[3].Text -ne 'Off') { throw 'Share summary incorrect.' }
$list.Items[0].Selected = $true
Update-SelectionActions
if (-not $manageButton.Enabled -or $browserCopy.Enabled) { throw 'Selection actions incorrect.' }
Refresh-Shares
if ($list.SelectedItems.Count -ne 1) { throw 'Refresh lost the selected folder.' }
$body = (Get-Command Show-ShareFolder).ScriptBlock.ToString().Replace(
    '$null = $shareDialog.ShowDialog($form)',
    'if ($accessBox.SelectedIndex -ne 0 -or $advanced.Checked -or $shareDialog.AcceptButton -ne $createButton) { throw "Share dialog defaults incorrect" }; $advanced.Checked = $true; if (-not $advanced.Checked) { throw "Share name editing unavailable" }')
Set-Item Function:Show-ShareFolder ([scriptblock]::Create($body))
Show-ShareFolder
$body = (Get-Command Show-ManageAccess).ScriptBlock.ToString().Replace(
    '$null = $accessDialog.ShowDialog($form)',
    'if (-not $accessDetails.Text.Contains("DEMO\reader") -or $browserEnabled.Checked -or $accessBox.SelectedIndex -ne 0) { throw "Manage access controls incorrect" }')
Set-Item Function:Show-ManageAccess ([scriptblock]::Create($body))
Show-ManageAccess
$body = (Get-Command Show-BrowserAccess).ScriptBlock.ToString().Replace(
    '$null = $dialog.ShowDialog($form)',
    'if ($choices.Items.Count -ne 1 -or -not $urlBox.ReadOnly) { throw "Browser controls missing" }')
Set-Item Function:Show-BrowserAccess ([scriptblock]::Create($body))
Show-BrowserAccess
$body = (Get-Command Show-SharingAccount).ScriptBlock.ToString().Replace(
    '$null = $dialog.ShowDialog($form)',
    'if (-not $password.UseSystemPasswordChar -or -not $confirmation.UseSystemPasswordChar -or $confirmation.Enabled) { throw "Password controls are incorrect" }; $mode.SelectedIndex = 1; if (-not $confirmation.Enabled) { throw "New account confirmation missing" }')
Set-Item Function:Show-SharingAccount ([scriptblock]::Create($body))
$accountBox = New-Object Windows.Forms.TextBox
$accountBox.Text = 'DEMO\reader'
try { Show-SharingAccount } finally { $accountBox.Dispose() }
$body = (Get-Command Show-NetworkSetup).ScriptBlock.ToString().Replace(
    '$null = $networkDialog.ShowDialog($form)',
    'if ($networkChoices.DropDownStyle -ne "DropDownList" -or $networkChoices.Items.Count -ne 1 -or $networkMap.Count -ne 1) { throw "Detected network choices missing from network setup dialog: style=$($networkChoices.DropDownStyle) items=$($networkChoices.Items.Count) map=$($networkMap.Count) details=$($networkDetails.Text) message=$($networkMessage.Text)" }; if ($restoreButton.Enabled) { throw "Restore should be disabled without saved settings" }; if ($stepsList.Columns.Count -ne 3 -or $networkDialog.AcceptButton -or $networkDialog.CancelButton -ne $closeButton) { throw "Network setup dialog layout incorrect" }')
Set-Item Function:Show-NetworkSetup ([scriptblock]::Create($body))
Show-NetworkSetup
Write-Output 'PASS: simplified main window, network setup dialog, selection actions, share dialog, per-folder access/browser controls, masked passwords and new-account mode.'
'@
if ($source -match 'function Show-BrowserAccess[\s\S]*?(?=\r?\nfunction |\r?\n\. |\r?\n\$form = )' -and $Matches[0] -match 'Allowed account|AccountSid|browserAccount|Test-BrowserShareAccount') {
    throw 'A separate browser account control remains.'
}
$source = $source.Replace('[System.Windows.Forms.Application]::Run($form)', $verification)
& ([scriptblock]::Create($source))
