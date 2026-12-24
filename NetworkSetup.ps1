# SMB Share Manager | NetworkSetup.ps1
# Author: Najam Khalil
# Detect trusted Wi-Fi/Ethernet networks, configure Windows private LAN access,
# and restore the previous network profile and firewall settings.

$script:NetworkBackupDirectory = Join-Path $env:ProgramData 'SMB Share Manager'
$script:NetworkBackup = Join-Path $script:NetworkBackupDirectory 'network-backup.json'

function Test-NetworkAdministrator {
    $principal = New-Object System.Security.Principal.WindowsPrincipal(
        [System.Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-AvailableNetworks {
    try {
        $profiles = @(Get-NetConnectionProfile -ErrorAction Stop)
    } catch {
        throw "Windows could not list network connections. $($_.Exception.Message)"
    }
    $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue)
    $addresses = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)
    $networks = @()
    foreach ($profile in $profiles) {
        if (-not $profile.Name -or -not $profile.InterfaceAlias) { continue }
        $adapter = $adapters | Where-Object { $_.InterfaceIndex -eq $profile.InterfaceIndex } | Select-Object -First 1
        if (-not $adapter) {
            $adapter = $adapters | Where-Object { $_.Name -eq $profile.InterfaceAlias } | Select-Object -First 1
        }
        $adapterText = if ($adapter) {
            "$($adapter.PhysicalMediaType) $($adapter.MediaType) $($adapter.Name) $($adapter.InterfaceDescription)"
        } else { '' }
        $type = if ($adapterText -match '(?i)802\.11|wireless|wi-fi|wifi|wlan') { 'Wi-Fi' } else { 'Ethernet' }
        $ips = @($addresses |
            Where-Object { $_.InterfaceIndex -eq $profile.InterfaceIndex } |
            Where-Object { $_.IPAddress -and $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
            ForEach-Object { [string]$_.IPAddress })
        $category = if ($profile.NetworkCategory) { [string]$profile.NetworkCategory } else { 'Unknown' }
        $ipText = if ($ips.Count) { " - $($ips -join ', ')" } else { '' }
        $networks += [pscustomobject]@{
            Key = "$([int]$profile.InterfaceIndex)|$($profile.Name)"
            Name = [string]$profile.Name
            InterfaceAlias = [string]$profile.InterfaceAlias
            InterfaceIndex = [int]$profile.InterfaceIndex
            Type = $type
            Category = $category
            IPv4 = $ips
            Display = "$type - $($profile.Name) ($($profile.InterfaceAlias)) - $category$ipText"
        }
    }
    return $networks
}

function Set-SmbLanFirewallRule {
    if (Get-NetFirewallRule -Name $script:FirewallName -ErrorAction SilentlyContinue) {
        # Recreate only this application's rule so its scope stays predictable.
        Remove-NetFirewallRule -Name $script:FirewallName -ErrorAction Stop
    }
    New-NetFirewallRule -Name $script:FirewallName -DisplayName 'SMB Share Manager - Private LAN' `
        -Direction Inbound -Action Allow -Enabled True -Profile Private `
        -Protocol TCP -LocalPort 445 -RemoteAddress LocalSubnet -EdgeTraversalPolicy Block -ErrorAction Stop | Out-Null
}

function Get-NetworkRuleSnapshot([string]$Name) {
    $rule = @(Get-NetFirewallRule -Name $Name -ErrorAction SilentlyContinue) | Select-Object -First 1
    if (-not $rule) {
        return [pscustomobject]@{ Name = $Name; Existed = $false }
    }
    $port = @($rule | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue) | Select-Object -First 1
    $address = @($rule | Get-NetFirewallAddressFilter -ErrorAction SilentlyContinue) | Select-Object -First 1
    $application = @($rule | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue) | Select-Object -First 1
    $enabled = $false
    if ($rule.Enabled -eq $true -or [string]$rule.Enabled -eq 'True') { $enabled = $true }
    return [pscustomobject]@{
        Name = $Name
        Existed = $true
        DisplayName = [string]$rule.DisplayName
        Enabled = $enabled
        Profile = if ($rule.Profile) { [string]$rule.Profile } else { 'Any' }
        Direction = if ($rule.Direction) { [string]$rule.Direction } else { 'Inbound' }
        Action = if ($rule.Action) { [string]$rule.Action } else { 'Allow' }
        Protocol = if ($port -and $port.Protocol) { [string]$port.Protocol } else { 'Any' }
        LocalPort = @($port.LocalPort | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        RemotePort = @($port.RemotePort | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        LocalAddress = @($address.LocalAddress | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        RemoteAddress = @($address.RemoteAddress | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        Program = if ($application -and $application.Program) { [string]$application.Program } else { 'Any' }
        EdgeTraversalPolicy = if ($rule.EdgeTraversalPolicy) { [string]$rule.EdgeTraversalPolicy } else { '' }
    }
}

function Get-NetworkBackup {
    if (-not (Test-Path -LiteralPath $script:NetworkBackup)) { return $null }
    try {
        $data = Get-Content -LiteralPath $script:NetworkBackup -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        if ($null -eq $data -or [int]$data.Version -ne 1) { return $null }
        return $data
    } catch {
        return $null
    }
}

function Save-NetworkBackupObject($Backup) {
    $directory = Split-Path -Parent $script:NetworkBackup
    if (-not (Test-Path -LiteralPath $directory)) {
        if ((Get-Command Initialize-BrowserConfigDirectory -ErrorAction SilentlyContinue) -and
            $script:WebConfigDirectory -and $directory -eq $script:WebConfigDirectory) {
            Initialize-BrowserConfigDirectory
        } else {
            $null = New-Item -ItemType Directory -Path $directory -Force
        }
    }
    $temporary = Join-Path $directory ([guid]::NewGuid().ToString() + '.tmp')
    try {
        ConvertTo-Json -InputObject $Backup -Depth 8 | Set-Content -LiteralPath $temporary -Encoding UTF8
        Move-Item -LiteralPath $temporary -Destination $script:NetworkBackup -Force
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Save-NetworkRestorePoint($Network) {
    $existing = Get-NetworkBackup
    $profiles = @()
    $rules = @()
    $createdAt = (Get-Date).ToString('o')
    if ($existing) {
        $profiles = @($existing.Profiles)
        $rules = @($existing.Rules)
        if ($existing.CreatedAt) { $createdAt = [string]$existing.CreatedAt }
    }
    $profileKey = "$([int]$Network.InterfaceIndex)|$([string]$Network.Name)"
    $knownProfile = @($profiles | Where-Object {
        "$([int]$_.InterfaceIndex)|$([string]$_.Name)" -eq $profileKey
    }).Count -gt 0
    if (-not $knownProfile) {
        $profiles += [pscustomobject]@{
            InterfaceIndex = [int]$Network.InterfaceIndex
            InterfaceAlias = [string]$Network.InterfaceAlias
            Name = [string]$Network.Name
            PreviousCategory = [string]$Network.Category
        }
    }
    $managedRules = @($script:FirewallName, $script:WebFirewall, $script:RedirectFirewall) |
        Where-Object { $_ } | Select-Object -Unique
    foreach ($ruleName in $managedRules) {
        if (-not @($rules | Where-Object { $_.Name -eq $ruleName }).Count) {
            $rules += Get-NetworkRuleSnapshot $ruleName
        }
    }
    $backup = [pscustomobject]@{
        Version = 1
        CreatedAt = $createdAt
        Profiles = @($profiles)
        Rules = @($rules)
    }
    Save-NetworkBackupObject $backup
}

function Restore-NetworkRuleSnapshot($Snapshot) {
    if (Get-NetFirewallRule -Name ([string]$Snapshot.Name) -ErrorAction SilentlyContinue) {
        Remove-NetFirewallRule -Name ([string]$Snapshot.Name) -ErrorAction Stop
    }
    if (-not $Snapshot.Existed) { return }
    $parameters = @{
        Name = [string]$Snapshot.Name
        DisplayName = [string]$Snapshot.DisplayName
        Enabled = [bool]$Snapshot.Enabled
        Profile = [string]$Snapshot.Profile
        Direction = [string]$Snapshot.Direction
        Action = [string]$Snapshot.Action
        Protocol = [string]$Snapshot.Protocol
    }
    if ($Snapshot.EdgeTraversalPolicy) {
        $parameters.EdgeTraversalPolicy = [string]$Snapshot.EdgeTraversalPolicy
    }
    foreach ($filter in @('LocalPort', 'RemotePort', 'LocalAddress', 'RemoteAddress')) {
        $values = @($Snapshot.$filter | Where-Object { $_ -and [string]$_ -ne 'Any' } | ForEach-Object { [string]$_ })
        if ($values.Count -gt 0) { $parameters[$filter] = $values }
    }
    if ($Snapshot.Program -and [string]$Snapshot.Program -ne 'Any') {
        $parameters.Program = [string]$Snapshot.Program
    }
    New-NetFirewallRule @parameters | Out-Null
}

function Invoke-NetworkAutoSetup {
    param(
        [Parameter(Mandatory = $true)]$Network,
        [scriptblock]$ReportCallback = $null
    )
    $steps = @(
        'Check administrator access',
        'Detect network connection',
        'Save current settings',
        'Set network to Private',
        'Start SMB service',
        'Configure SMB firewall',
        'Configure browser firewall',
        'Verify LAN readiness'
    )
    $report = {
        param([string]$Step, [string]$Status, [string]$Detail = '')
        if ($ReportCallback) { & $ReportCallback $Step $Status $Detail }
    }
    foreach ($stepName in $steps) { & $report $stepName 'Pending' '' }
    $target = $null
    $current = 0
    try {
        & $report $steps[$current] 'Running' ''
        if (-not (Test-NetworkAdministrator)) {
            throw 'Administrator access is required to configure Windows network and firewall settings. Restart SMB Share Manager as an administrator.'
        }
        & $report $steps[$current] 'Done' 'Running with administrator access.'
        $current++

        & $report $steps[$current] 'Running' ''
        $target = @(Get-AvailableNetworks) | Where-Object { $_.Key -eq $Network.Key } | Select-Object -First 1
        if (-not $target) {
            throw 'The selected network is no longer connected. Refresh the network list and try again.'
        }
        $ipSummary = if (@($target.IPv4).Count) { "IPv4 $($target.IPv4 -join ', ')" } else { 'no IPv4 address yet' }
        & $report $steps[$current] 'Done' "$($target.Type) '$($target.Name)' on $($target.InterfaceAlias) ($ipSummary)."
        $current++

        & $report $steps[$current] 'Running' ''
        Save-NetworkRestorePoint $target
        & $report $steps[$current] 'Done' 'Previous profile and firewall settings saved so they can be restored later.'
        $current++

        & $report $steps[$current] 'Running' ''
        if ($target.Category -eq 'Private') {
            & $report $steps[$current] 'Done' "Already Private on $($target.InterfaceAlias)."
        } else {
            try {
                Set-NetConnectionProfile -InterfaceIndex $target.InterfaceIndex -NetworkCategory Private -ErrorAction Stop
            } catch {
                throw "Windows could not set '$($target.Name)' to Private. An organization policy may restrict network locations. Ask your network administrator or connect to an approved network. $($_.Exception.Message)"
            }
            $verified = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue) |
                Where-Object { $_.InterfaceIndex -eq $target.InterfaceIndex } | Select-Object -First 1
            if (-not $verified -or [string]$verified.NetworkCategory -ne 'Private') {
                $actual = if ($verified) { [string]$verified.NetworkCategory } else { 'unknown' }
                throw "Windows did not change '$($target.Name)' to Private (current: $actual). An organization policy may restrict network locations."
            }
            & $report $steps[$current] 'Done' "Set to Private. Other networks were not changed."
        }
        $current++

        & $report $steps[$current] 'Running' ''
        $service = Get-Service -Name LanmanServer -ErrorAction Stop
        if ($service.Status -ne 'Running') {
            Start-Service -Name LanmanServer -ErrorAction Stop
            $service = Get-Service -Name LanmanServer -ErrorAction Stop
        }
        if ($service.Status -ne 'Running') {
            throw 'The Windows SMB Server service (LanmanServer) is not running. A policy may prevent it from starting.'
        }
        & $report $steps[$current] 'Done' 'Windows SMB Server service is running.'
        $current++

        & $report $steps[$current] 'Running' ''
        try {
            Set-SmbLanFirewallRule
        } catch {
            throw "Windows could not create the SMB firewall rule. An organization policy may restrict firewall changes. $($_.Exception.Message)"
        }
        & $report $steps[$current] 'Done' 'Allowed TCP 445 from the local subnet on Private networks only.'
        $current++

        & $report $steps[$current] 'Running' ''
        $browserActive = ($script:WebGrants -and @($script:WebGrants.Keys).Count -gt 0) -or ($script:WebServer -ne $null)
        $browserRuleExists = $false
        if ($script:WebFirewall) {
            $browserRuleExists = [bool](Get-NetFirewallRule -Name $script:WebFirewall -ErrorAction SilentlyContinue)
        }
        if ($browserActive -or $browserRuleExists) {
            if (-not (Get-Command Set-BrowserLanFirewallRule -ErrorAction SilentlyContinue)) {
                throw 'Browser firewall support is not available in this installation.'
            }
            try {
                Set-BrowserLanFirewallRule
            } catch {
                throw "Windows could not create the browser firewall rule. An organization policy may restrict firewall changes. $($_.Exception.Message)"
            }
            if ($script:WebServer -and (Get-Command Sync-BrowserRedirect -ErrorAction SilentlyContinue)) {
                try { Sync-BrowserRedirect } catch { }
            }
            & $report $steps[$current] 'Done' "Allowed TCP $($script:WebPort) from the local subnet on Private networks only."
        } else {
            & $report $steps[$current] 'Skipped' 'No browser-enabled folders yet. Its firewall rule is added when you enable browser access.'
        }
        $current++

        & $report $steps[$current] 'Running' ''
        $ips = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $target.InterfaceIndex -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -and $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
            ForEach-Object { [string]$_.IPAddress })
        if ($ips.Count) {
            $message = "Network configured. LAN sharing is ready on $($ips -join ', ')."
            & $report $steps[$current] 'Done' "Ready on $($ips -join ', '). Use the PC name or this IPv4 address from another device on the same trusted network."
        } else {
            $message = 'Network profile and firewall are ready, but no IPv4 address was found yet. Check the connection and refresh.'
            & $report $steps[$current] 'Warning' 'No IPv4 address was found for this network yet. Check the Wi-Fi/Ethernet connection and try Refresh.'
        }
        return [pscustomobject]@{ Success = $true; Message = $message; Network = $target }
    } catch {
        $message = $_.Exception.Message
        & $report $steps[$current] 'Failed' $message
        for ($index = $current + 1; $index -lt $steps.Count; $index++) {
            & $report $steps[$index] 'Not run' ''
        }
        return [pscustomobject]@{ Success = $false; Message = $message; Network = $target }
    }
}

function Restore-NetworkSettings {
    param([scriptblock]$ReportCallback = $null)
    $steps = @('Load saved settings', 'Restore network profile', 'Restore firewall rules', 'Finish')
    $report = {
        param([string]$Step, [string]$Status, [string]$Detail = '')
        if ($ReportCallback) { & $ReportCallback $Step $Status $Detail }
    }
    foreach ($stepName in $steps) { & $report $stepName 'Pending' '' }
    $current = 0
    try {
        & $report $steps[$current] 'Running' ''
        $backup = Get-NetworkBackup
        if (-not $backup) {
            throw 'No previous network settings are saved to restore.'
        }
        & $report $steps[$current] 'Done' "Saved settings loaded from $($backup.CreatedAt)."
        $current++

        & $report $steps[$current] 'Running' ''
        $noteList = @()
        $skipList = @()
        $errorList = @()
        foreach ($entry in @($backup.Profiles)) {
            if ($null -eq $entry -or -not $entry.InterfaceIndex) { continue }
            $label = if ($entry.Name) { [string]$entry.Name } else { "interface $($entry.InterfaceIndex)" }
            try {
                $profile = @(Get-NetConnectionProfile -ErrorAction Stop) |
                    Where-Object { $_.InterfaceIndex -eq [int]$entry.InterfaceIndex } | Select-Object -First 1
                if (-not $profile) {
                    $skipList += "'$label' is not connected"
                    continue
                }
                if ([string]$profile.Name -ne [string]$entry.Name) {
                    $skipList += "'$label' is not connected on $($entry.InterfaceAlias); another network was left unchanged"
                    continue
                }
                $previousCategory = [string]$entry.PreviousCategory
                if ($previousCategory -notin @('Public', 'Private')) {
                    $skipList += "previous category for '$label' ($previousCategory) cannot be restored automatically"
                    continue
                }
                if ([string]$profile.NetworkCategory -ne $previousCategory) {
                    Set-NetConnectionProfile -InterfaceIndex ([int]$entry.InterfaceIndex) `
                        -NetworkCategory $previousCategory -ErrorAction Stop
                }
                $verified = @(Get-NetConnectionProfile -ErrorAction Stop) |
                    Where-Object { $_.InterfaceIndex -eq [int]$entry.InterfaceIndex } | Select-Object -First 1
                if (-not $verified -or [string]$verified.NetworkCategory -ne $previousCategory) {
                    throw "Windows did not restore '$label' to $previousCategory."
                }
                $noteList += "'$label' restored to $previousCategory."
            } catch {
                $errorList += "$label`: $($_.Exception.Message)"
            }
        }
        if ($errorList.Count) {
            throw ($errorList -join ' ')
        }
        $profileDetail = @($noteList) + @($skipList | ForEach-Object { "$_ (skipped)" })
        if ($profileDetail.Count) {
            & $report $steps[$current] 'Done' ($profileDetail -join '. ')
        } else {
            & $report $steps[$current] 'Done' 'No saved network profile changes needed restoring.'
        }
        $current++

        & $report $steps[$current] 'Running' ''
        $ruleNotes = @()
        $ruleErrors = @()
        foreach ($snapshot in @($backup.Rules)) {
            if ($null -eq $snapshot -or -not $snapshot.Name) { continue }
            try {
                Restore-NetworkRuleSnapshot $snapshot
                if ($snapshot.Existed) { $ruleNotes += "$($snapshot.Name) restored" }
                else { $ruleNotes += "$($snapshot.Name) removed" }
            } catch {
                $ruleErrors += "$($snapshot.Name): $($_.Exception.Message)"
            }
        }
        if ($ruleErrors.Count) {
            throw ($ruleErrors -join ' ')
        }
        & $report $steps[$current] 'Done' $(if ($ruleNotes.Count) { $ruleNotes -join '; ' } else { 'No saved firewall changes needed restoring.' })
        $current++

        & $report $steps[$current] 'Running' ''
        if ($script:WebServer -and (Get-Command Sync-BrowserRedirect -ErrorAction SilentlyContinue)) {
            try { Sync-BrowserRedirect } catch { }
        }
        if ($skipList.Count) {
            $skipDetail = $skipList -join '; '
            & $report $steps[$current] 'Warning' "Firewall settings were restored, but network profile restore was skipped: $skipDetail. Saved restore settings were kept so you can try again when that network is connected."
            return [pscustomobject]@{
                Success = $true
                Message = "Firewall settings restored, but this network could not be restored yet: $skipDetail. Connect that network and choose Restore previous settings again."
            }
        }
        if (Test-Path -LiteralPath $script:NetworkBackup) {
            Remove-Item -LiteralPath $script:NetworkBackup -Force -ErrorAction Stop
        }
        & $report $steps[$current] 'Done' 'Previous network settings restored. The saved restore point was cleared.'
        return [pscustomobject]@{ Success = $true; Message = 'Previous network settings restored.' }
    } catch {
        $message = $_.Exception.Message
        & $report $steps[$current] 'Failed' $message
        for ($index = $current + 1; $index -lt $steps.Count; $index++) {
            & $report $steps[$index] 'Not run' ''
        }
        return [pscustomobject]@{
            Success = $false
            Message = "$message Saved restore settings were kept so you can try again."
        }
    }
}

function Show-NetworkSetup {
    $networkDialog = New-Object Windows.Forms.Form
    $networkDialog.Text = 'Configure Network Automatically'
    $networkDialog.ClientSize = New-Object Drawing.Size(780, 640)
    $networkDialog.FormBorderStyle = 'FixedDialog'
    $networkDialog.MaximizeBox = $false
    $networkDialog.MinimizeBox = $false
    $networkDialog.StartPosition = 'CenterParent'
    $networkDialog.Font = $form.Font

    $heading = Add-Label $networkDialog 'Configure Network Automatically' 20 16 720 28
    $heading.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
    $null = Add-Label $networkDialog 'Choose the Wi-Fi or Ethernet network you trust. Only that network is changed to Private; other networks, including Public networks, stay protected. Firewall access is limited to the local subnet on Private networks.' 20 46 740 48

    $null = Add-Label $networkDialog 'Trusted network' 20 104 400
    $networkChoices = New-Object Windows.Forms.ComboBox
    $networkChoices.SetBounds(20, 130, 530, 28)
    $networkChoices.DropDownStyle = 'DropDownList'
    $networkDialog.Controls.Add($networkChoices)
    $detectButton = Add-Button $networkDialog 'Detect networks' 560 127 200 { }

    $networkDetails = Add-Label $networkDialog '' 20 168 740 42
    $networkDetails.ForeColor = [Drawing.Color]::FromArgb(45, 87, 120)
    $networkMap = @{}
    $loadNetworks = {
        $networkChoices.Items.Clear()
        $networkMap.Clear()
        try {
            $found = @(Get-AvailableNetworks)
            foreach ($network in $found) {
                $label = $network.Display
                $suffix = 2
                while ($networkMap.ContainsKey($label)) {
                    $label = "$($network.Display) [$suffix]"
                    $suffix++
                }
                $networkMap[$label] = $network
                $networkChoices.Items.Add($label) | Out-Null
            }
            if ($networkChoices.Items.Count -gt 0) {
                $networkChoices.SelectedIndex = 0
                $networkMessage.Text = 'Select a trusted network, then choose Configure automatically.'
                $networkMessage.ForeColor = [Drawing.Color]::FromArgb(45, 87, 120)
            } else {
                $networkDetails.Text = 'No active Wi-Fi or Ethernet connection was found. Connect to your trusted network first, then choose Detect networks.'
                $networkMessage.Text = 'No selectable network connection was found.'
                $networkMessage.ForeColor = [Drawing.Color]::DarkGoldenrod
            }
        } catch {
            $networkDetails.Text = ''
            $networkMessage.Text = $_.Exception.Message
            $networkMessage.ForeColor = [Drawing.Color]::Firebrick
        }
    }
    $networkChoices.Add_SelectedIndexChanged({
        $key = [string]$networkChoices.SelectedItem
        if (-not $key -or -not $networkMap.ContainsKey($key)) {
            $networkDetails.Text = ''
            return
        }
        $network = $networkMap[$key]
        $ipText = if (@($network.IPv4).Count) { $network.IPv4 -join ', ' } else { 'no IPv4 address yet' }
        $networkDetails.Text = "$($network.Type) connection '$($network.Name)' on $($network.InterfaceAlias). Current Windows profile: $($network.Category). IPv4: $ipText."
    })

    $configureButton = Add-Button $networkDialog 'Configure automatically' 20 220 200 { }
    $restoreButton = Add-Button $networkDialog 'Restore previous settings' 230 220 210 { }
    $settingsButton = Add-Button $networkDialog 'Windows network settings...' 450 220 200 {
        Invoke-UiAction { Start-Process 'ms-settings:network-status' }
    }

    $null = Add-Label $networkDialog 'Configuration steps' 20 268 400 22
    $stepsList = New-Object Windows.Forms.ListView
    $stepsList.SetBounds(20, 292, 740, 236)
    $stepsList.View = 'Details'
    $stepsList.FullRowSelect = $true
    $stepsList.MultiSelect = $false
    $stepsList.HideSelection = $false
    $stepsList.GridLines = $false
    $null = $stepsList.Columns.Add('Step', 205)
    $null = $stepsList.Columns.Add('Status', 85)
    $null = $stepsList.Columns.Add('Details', 425)
    $networkDialog.Controls.Add($stepsList)

    $networkMessage = Add-Label $networkDialog '' 20 538 590 48
    $networkMessage.ForeColor = [Drawing.Color]::FromArgb(45, 87, 120)
    $closeButton = Add-Button $networkDialog 'Close' 640 594 120 { $networkDialog.Close() }
    $closeButton.DialogResult = 'Cancel'
    $networkDialog.CancelButton = $closeButton

    $updateStep = {
        param([string]$Step, [string]$StepStatus, [string]$Detail = '')
        $row = $null
        foreach ($item in $stepsList.Items) {
            if ([string]$item.SubItems[0].Text -eq $Step) { $row = $item; break }
        }
        if (-not $row) {
            $row = New-Object Windows.Forms.ListViewItem($Step)
            $null = $row.SubItems.Add($StepStatus)
            $null = $row.SubItems.Add($Detail)
            $stepsList.Items.Add($row) | Out-Null
        } else {
            $row.SubItems[1].Text = $StepStatus
            $row.SubItems[2].Text = $Detail
        }
        switch ($StepStatus) {
            'Done' { $row.ForeColor = [Drawing.Color]::DarkGreen }
            'Warning' { $row.ForeColor = [Drawing.Color]::DarkGoldenrod }
            'Failed' { $row.ForeColor = [Drawing.Color]::Firebrick }
            'Not run' { $row.ForeColor = [Drawing.Color]::SlateGray }
            'Skipped' { $row.ForeColor = [Drawing.Color]::SlateGray }
            default { $row.ForeColor = [Drawing.Color]::Black }
        }
        try { [Windows.Forms.Application]::DoEvents() } catch { }
    }
    $refreshRestore = {
        $restoreButton.Enabled = $null -ne (Get-NetworkBackup)
        if ($restoreButton.Enabled) {
            $backup = Get-NetworkBackup
            $restoreButton.Text = 'Restore previous settings'
            if ($backup -and $backup.CreatedAt) {
                $networkMessage.Text = "Previous settings are saved for restore (from $($backup.CreatedAt))."
            }
        }
    }
    $detectButton.Add_Click({
        & $loadNetworks
        & $refreshRestore
    })
    $configureButton.Add_Click({
        $key = [string]$networkChoices.SelectedItem
        if (-not $key -or -not $networkMap.ContainsKey($key)) {
            $networkMessage.Text = 'Select a Wi-Fi or Ethernet network first.'
            $networkMessage.ForeColor = [Drawing.Color]::DarkGoldenrod
            return
        }
        $target = $networkMap[$key]
        $stepsList.Items.Clear()
        $configureButton.Enabled = $false
        $restoreButton.Enabled = $false
        $detectButton.Enabled = $false
        $networkMessage.Text = 'Configuring Windows for the selected trusted network...'
        $networkMessage.ForeColor = [Drawing.Color]::FromArgb(45, 87, 120)
        $resultMessage = $networkMessage.Text
        $resultColor = $networkMessage.ForeColor
        try {
            $result = Invoke-NetworkAutoSetup -Network $target -ReportCallback {
                param($step, $stepStatus, $detail)
                & $updateStep $step $stepStatus $detail
            }
            $resultMessage = $result.Message
            $resultColor = if ($result.Success) { [Drawing.Color]::DarkGreen } else { [Drawing.Color]::Firebrick }
            Invoke-UiAction { Refresh-Shares }
        } catch {
            $resultMessage = $_.Exception.Message
            $resultColor = [Drawing.Color]::Firebrick
        } finally {
            $configureButton.Enabled = $true
            $detectButton.Enabled = $true
            & $loadNetworks
            & $refreshRestore
            $networkMessage.Text = $resultMessage
            $networkMessage.ForeColor = $resultColor
        }
    })
    $restoreButton.Add_Click({
        $stepsList.Items.Clear()
        $configureButton.Enabled = $false
        $restoreButton.Enabled = $false
        $detectButton.Enabled = $false
        $networkMessage.Text = 'Restoring the previous Windows network settings...'
        $networkMessage.ForeColor = [Drawing.Color]::FromArgb(45, 87, 120)
        $resultMessage = $networkMessage.Text
        $resultColor = $networkMessage.ForeColor
        try {
            $result = Restore-NetworkSettings -ReportCallback {
                param($step, $stepStatus, $detail)
                & $updateStep $step $stepStatus $detail
            }
            $resultMessage = $result.Message
            $resultColor = if ($result.Success) { [Drawing.Color]::DarkGreen } else { [Drawing.Color]::Firebrick }
            Invoke-UiAction { Refresh-Shares }
        } catch {
            $resultMessage = $_.Exception.Message
            $resultColor = [Drawing.Color]::Firebrick
        } finally {
            $configureButton.Enabled = $true
            $detectButton.Enabled = $true
            & $loadNetworks
            & $refreshRestore
            $networkMessage.Text = $resultMessage
            $networkMessage.ForeColor = $resultColor
        }
    })

    & $loadNetworks
    & $refreshRestore
    try { $null = $networkDialog.ShowDialog($form) } finally { $networkDialog.Dispose() }
}
