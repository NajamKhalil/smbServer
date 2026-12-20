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
function Get-SmbShare { [pscustomobject]@{ Name = 'Test share'; Path = $root; Special = $false } }
$body = (Get-Command Show-BrowserAccess).ScriptBlock.ToString().Replace(
    '$null = $dialog.ShowDialog($form)',
    'if ($choices.Items.Count -ne 1 -or -not $urlBox.ReadOnly) { throw "Browser controls missing" }')
Set-Item Function:Show-BrowserAccess ([scriptblock]::Create($body))
Show-BrowserAccess
$body = (Get-Command Show-SharingAccount).ScriptBlock.ToString().Replace(
    '$null = $dialog.ShowDialog($form)',
    'if (-not $password.UseSystemPasswordChar -or -not $confirmation.UseSystemPasswordChar -or $confirmation.Enabled) { throw "Password controls are incorrect" }; $mode.SelectedIndex = 1; if (-not $confirmation.Enabled) { throw "New account confirmation missing" }')
Set-Item Function:Show-SharingAccount ([scriptblock]::Create($body))
Show-SharingAccount
Write-Output 'PASS: main UI, shared SMB browser credentials, masked passwords, and new-account mode.'
'@
if ($source -match 'function Show-BrowserAccess[\s\S]*?(?=\r?\nfunction |\r?\n\. |\r?\n\$form = )' -and $Matches[0] -match 'Allowed account|AccountSid|browserAccount|Test-BrowserShareAccount') {
    throw 'A separate browser account control remains.'
}
$source = $source.Replace('[System.Windows.Forms.Application]::Run($form)', $verification)
& ([scriptblock]::Create($source))
