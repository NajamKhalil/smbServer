# SMB Share Manager | SharingAccount.ps1
# Author: Najam Khalil
# Manage Windows accounts used for folder sharing.

function Show-SharingAccount([switch]$ForShare) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'SMB username and password'
    $dialog.ClientSize = New-Object Drawing.Size(690, 460)
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.StartPosition = 'CenterParent'
    $dialog.Font = $form.Font
    $null = Add-Label $dialog 'Use the same Windows account for SMB and HTTPS browser sign-in.' 20 18 650
    $mode = New-Object Windows.Forms.ComboBox
    $mode.SetBounds(20, 55, 650, 28)
    $mode.DropDownStyle = 'DropDownList'
    $mode.Items.AddRange(@('Use existing Windows account', 'Create a new local sharing account'))
    $mode.SelectedIndex = 0
    $dialog.Controls.Add($mode)
    $null = Add-Label $dialog 'Username' 20 103 140
    $username = Add-TextBox $dialog 165 100 505 $accountBox.Text
    $null = Add-Label $dialog 'Password' 20 146 140
    $password = Add-TextBox $dialog 165 143 505
    $password.UseSystemPasswordChar = $true
    $null = Add-Label $dialog 'Confirm password' 20 189 145
    $confirmation = Add-TextBox $dialog 165 186 505
    $confirmation.UseSystemPasswordChar = $true
    $confirmation.Enabled = $false
    $mode.Add_SelectedIndexChanged({
        $confirmation.Enabled = $mode.SelectedIndex -eq 1
        $password.Clear()
        $confirmation.Clear()
        if ($mode.SelectedIndex -eq 1) { $username.Clear() }
        else { $username.Text = $accountBox.Text }
    })
    $grantFolder = New-Object Windows.Forms.CheckBox
    $grantFolder.SetBounds(20, 230, 650, 28)
    $grantFolder.Text = 'Grant this account access to this folder in Windows'
    $grantFolder.Checked = $true
    $dialog.Controls.Add($grantFolder)
    $existingShare = New-Object Windows.Forms.CheckBox
    $existingShare.SetBounds(20, 265, 650, 28)
    $existingShare.Text = 'Also grant access to this shared folder'
    $existingShare.Checked = [bool]$ForShare
    $existingShare.Visible = [bool]$ForShare
    $existingShare.Enabled = $false
    $dialog.Controls.Add($existingShare)
    $null = Add-Label $dialog 'Uses the Read only / Read and write setting you selected. Existing accounts' 20 310 650
    $null = Add-Label $dialog 'are verified, not reset. Passwords are never saved in app settings.' 20 334 650
    $null = Add-Button $dialog 'Apply account' 165 385 170 {
        Invoke-UiAction {
            $account = $username.Text.Trim()
            $path = $null
            $selectedShare = $null
            if ($existingShare.Checked) { $selectedShare = Get-SelectedShare }
            if ($grantFolder.Checked) {
                $path = if ($selectedShare) { Get-ShareFolder $selectedShare.Path } else { Get-ShareFolder $folderBox.Text }
                $null = [WebFolderServer]::Resolve($path, [string[]]@())
            }
            if ([string]::IsNullOrEmpty($password.Text)) { throw 'Enter the account password, not a Windows Hello PIN.' }
            if ($mode.SelectedIndex -eq 1) {
                if ($account.Length -gt 20 -or $account -match '["/\\\[\]:;|=,+*?<>@\s]' -or
                    $account -match '^\.+$' -or [string]::IsNullOrWhiteSpace($account)) {
                    throw 'For a new local account, use a simple username up to 20 characters (without PC\ prefix).'
                }
                if ($password.Text -cne $confirmation.Text) { throw 'The passwords do not match.' }
                if (Get-LocalUser -Name $account -ErrorAction SilentlyContinue) {
                    throw 'That local account already exists. Choose Use existing Windows account.'
                }
                $secret = ConvertTo-SecureString $password.Text -AsPlainText -Force
                try {
                    $user = New-LocalUser -Name $account -Password $secret `
                        -Description 'SMB Share Manager sharing account' -ErrorAction Stop
                    $account = "$env:COMPUTERNAME\$($user.Name)"
                    # Standard Users group only; never Administrators.
                    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user -ErrorAction Stop
                } finally { $secret.Dispose() }
            }
            $identity = [WindowsSignIn]::Authenticate($account, $password.Text)
            try { $account = $identity.Name; $sid = $identity.User }
            finally { $identity.Dispose() }
            # Record the selected identity before any optional ACL operation, so a
            # created account remains visible if the folder ACL cannot be changed.
            $accountBox.Text = $account
            if ($path) {
                $rights = if ($accessBox.SelectedIndex -eq 0) { 'ReadAndExecute' } else { 'Modify' }
                $acl = Get-Acl -LiteralPath $path
                $rule = New-Object Security.AccessControl.FileSystemAccessRule(
                    $sid, $rights, 'ContainerInherit, ObjectInherit', 'None', 'Allow')
                $acl.AddAccessRule($rule)
                Set-Acl -LiteralPath $path -AclObject $acl
            }
            if ($selectedShare) {
                $shareRight = if ($accessBox.SelectedIndex -eq 0) { 'Read' } else { 'Change' }
                Grant-SmbShareAccess -Name $selectedShare.Name -AccountName $account -AccessRight $shareRight -Force | Out-Null
                Refresh-Shares
            }
            $password.Clear()
            $confirmation.Clear()
            $status.Text = if ($selectedShare) { "Account access granted to '$($selectedShare.Name)'." } else {
                "Account ready: $account. Choose Share folder to use it."
            }
            $dialog.Close()
        }
    }
    try { $null = $dialog.ShowDialog($form) }
    finally { $password.Clear(); $confirmation.Clear(); $dialog.Dispose() }
}
