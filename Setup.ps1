#Requires -Version 5.1
# SMB Share Manager | Setup.ps1
# Author: Najam Khalil
# Install, update, or remove SMB Share Manager.

[CmdletBinding()]
param([switch]$Uninstall)

$ErrorActionPreference = 'Stop'
$appName = 'SMB Share Manager'
$taskName = 'SmbShareManager-Logon'
$installDir = Join-Path $env:ProgramFiles $appName
$menuDir = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) $appName
$registryPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\SmbShareManager'
$powershell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

Add-Type -AssemblyName System.Windows.Forms
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        $arguments = '-NoProfile -STA -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        if ($Uninstall) { $arguments += ' -Uninstall' }
        $process = Start-Process $powershell -Verb RunAs -ArgumentList $arguments -Wait -PassThru
        exit $process.ExitCode
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Setup needs administrator access.`r`n$($_.Exception.Message)", $appName) | Out-Null
        exit 1
    }
}

function Stop-InstalledApp {
    $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($task) { Stop-ScheduledTask -TaskName $taskName }
    # Match the exact installed script argument, not unrelated PowerShell windows.
    $scriptArgument = '"' + (Join-Path $installDir 'SmbShareManager.ps1') + '"'
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and
            $_.CommandLine.IndexOf($scriptArgument, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop }
}

try {
    if ($Uninstall) {
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "Uninstall $appName?`r`n`r`nThe app, sign-in task, and browser links will be removed. Existing SMB shares, files, and SMB firewall settings will be kept.",
            $appName, 'YesNo', 'Question', 'Button2')
        if ($answer -ne 'Yes') { exit 0 }
        Stop-InstalledApp
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        }
        if (Test-Path -LiteralPath $menuDir) { Remove-Item -LiteralPath $menuDir -Recurse -Force }
        if (Test-Path $registryPath) { Remove-Item $registryPath -Recurse -Force }
        # Only delete known app files; leave any unrelated user-added files alone.
        foreach ($file in @('SmbShareManager.ps1', 'SmbShareManager.ico', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'MediaIndex.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'NetworkSetup.ps1', 'Launcher.html', 'Launcher.js', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'OfficePreview.mjs', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt', 'ffmpeg.exe', 'FFMPEG-LICENSE.txt')) {
            $path = Join-Path $installDir $file
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
        $browserConfig = Join-Path $env:ProgramData 'SMB Share Manager\browser.json'
        if (Test-Path -LiteralPath $browserConfig) { Remove-Item -LiteralPath $browserConfig -Force }
        $networkBackup = Join-Path $env:ProgramData 'SMB Share Manager\network-backup.json'
        if (Test-Path -LiteralPath $networkBackup) { Remove-Item -LiteralPath $networkBackup -Force }
        foreach ($suffix in @('', '-journal', '-wal', '-shm')) {
            $index = Join-Path (Split-Path $browserConfig -Parent) ("media-index.sqlite" + $suffix)
            if (Test-Path -LiteralPath $index -PathType Leaf) { Remove-Item -LiteralPath $index -Force }
        }
        if (Get-NetFirewallRule -Name 'SmbShareManager-Browser-Redirect' -ErrorAction SilentlyContinue) {
            Remove-NetFirewallRule -Name 'SmbShareManager-Browser-Redirect'
        }
        if (Get-NetFirewallRule -Name 'SmbShareManager-Browser-Private-LAN' -ErrorAction SilentlyContinue) {
            Remove-NetFirewallRule -Name 'SmbShareManager-Browser-Private-LAN'
        }
        $tlsConfig = Join-Path $env:ProgramData 'SMB Share Manager\https.json'
        if (Test-Path -LiteralPath $tlsConfig) {
            $tls = Get-Content -LiteralPath $tlsConfig -Raw | ConvertFrom-Json
            $binding = & "$env:SystemRoot\System32\netsh.exe" http show sslcert 'ipport=0.0.0.0:8443' 2>&1
            if ($LASTEXITCODE -eq 0 -and ($binding -join ' ') -match 'A1D6CF10-1B49-4FC0-AB1B-126D049F90C7') {
                $null = & "$env:SystemRoot\System32\netsh.exe" http delete sslcert 'ipport=0.0.0.0:8443' 2>&1
                if ($LASTEXITCODE -ne 0) { throw 'Could not remove the app HTTPS certificate binding.' }
            }
            if ($tls.Thumbprint -match '^[A-Fa-f0-9]{40}$') {
                $cert = Get-Item "Cert:\LocalMachine\My\$($tls.Thumbprint)" -ErrorAction SilentlyContinue
                if ($cert -and $cert.FriendlyName -eq 'SMB Share Manager HTTPS') {
                    Remove-Item -LiteralPath $cert.PSPath -DeleteKey -Force
                }
            }
            Remove-Item -LiteralPath $tlsConfig -Force
        }
        if ((Test-Path -LiteralPath $installDir) -and
            @(Get-ChildItem -LiteralPath $installDir -Force).Count -eq 0) {
            Remove-Item -LiteralPath $installDir -Force
        }
        [System.Windows.Forms.MessageBox]::Show('Uninstalled. Existing shares and files were kept.', $appName) | Out-Null
        exit 0
    }

    $answer = [System.Windows.Forms.MessageBox]::Show(
        "Install $appName to:`r`n$installDir`r`n`r`nThe app will start in the system tray when $($identity.Name) signs in. Windows SMB sharing will start at boot.`r`n`r`nInstall now?",
        $appName, 'YesNo', 'Question')
    if ($answer -ne 'Yes') { exit 0 }
    foreach ($command in @('Get-SmbShare', 'Register-ScheduledTask', 'New-NetFirewallRule')) {
        $null = Get-Command $command -ErrorAction Stop
    }
    $files = @('SmbShareManager.ps1', 'SmbShareManager.ico', 'Setup.ps1', 'Start SMB Share Manager.cmd', 'README.md', 'BrowserAccess.ps1', 'BrowserServer.cs', 'MediaIndex.cs', 'BrowserTls.ps1', 'SharingAccount.ps1', 'NetworkSetup.ps1', 'Launcher.html', 'Launcher.js', 'WebApp.html', 'WebApp.css', 'WebApp.js', 'OfficePreview.mjs', 'PdfRenderer.mjs', 'PdfWorker.mjs', 'PDFJS-LICENSE.txt')
    # Optional payload: video conversion is available only when FFmpeg is bundled.
    $optional = @{
        'ffmpeg.exe' = @('ffmpeg.exe', 'dist\ffmpeg\bin\ffmpeg.exe')
        'FFMPEG-LICENSE.txt' = @('FFMPEG-LICENSE.txt', 'dist\ffmpeg\FFMPEG-LICENSE.txt')
    }
    foreach ($file in $files) {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
            throw "Missing installation file: $file. Keep the distribution files together."
        }
    }
    $sources = @{}
    foreach ($file in $optional.Keys) {
        foreach ($candidate in $optional[$file]) {
            $candidatePath = Join-Path $PSScriptRoot $candidate
            if (Test-Path -LiteralPath $candidatePath -PathType Leaf) {
                $sources[$file] = $candidatePath
                $files += $file
                break
            }
        }
    }
    Stop-InstalledApp
    # Remove the v1.3 HTTP rule; HTTPS access is explicitly enabled in the app.
    $browserRule = Get-NetFirewallRule -Name 'SmbShareManager-Browser-Private-LAN' -ErrorAction SilentlyContinue
    if ($browserRule -and @($browserRule | Get-NetFirewallPortFilter | Where-Object LocalPort -eq '8080').Count) {
        Remove-NetFirewallRule -Name 'SmbShareManager-Browser-Private-LAN'
    }
    $null = New-Item -ItemType Directory -Path $installDir -Force
    if ((Get-Item -LiteralPath $installDir).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'The installation directory must not be a symbolic link or junction.'
    }
    # Elevated startup scripts must be writable only by administrators and SYSTEM.
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $admins = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl.SetOwner($admins)
    foreach ($entry in @(
        @('S-1-5-32-544', 'FullControl'),
        @('S-1-5-18', 'FullControl'),
        @('S-1-5-32-545', 'ReadAndExecute')
    )) {
        $sid = New-Object System.Security.Principal.SecurityIdentifier($entry[0])
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $sid, $entry[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $installDir -AclObject $acl
    foreach ($file in $files) {
        $source = if ($sources.ContainsKey($file)) { $sources[$file] } else { Join-Path $PSScriptRoot $file }
        $destination = Join-Path $installDir $file
        if ($source -ne $destination) {
            if (Test-Path -LiteralPath $destination) {
                if ((Get-Item -LiteralPath $destination).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw "Installation file is a link: $destination"
                }
                Remove-Item -LiteralPath $destination -Force
            }
            Copy-Item -LiteralPath $source -Destination $destination
        }
    }
    $appScript = Join-Path $installDir 'SmbShareManager.ps1'
    $appArguments = '-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $appScript
    $action = New-ScheduledTaskAction -Execute $powershell -Argument "$appArguments -StartMinimized" -WorkingDirectory $installDir
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
    $taskPrincipal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Principal $taskPrincipal -Settings $settings `
        -Description 'Start SMB Share Manager in the tray at sign-in.' -Force | Out-Null

    Set-Service -Name LanmanServer -StartupType Automatic
    Start-Service -Name LanmanServer

    $null = New-Item -ItemType Directory -Path $menuDir -Force
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut((Join-Path $menuDir "$appName.lnk"))
    $shortcut.TargetPath = $powershell
    $shortcut.Arguments = $appArguments
    $shortcut.WorkingDirectory = $installDir
    $appIcon = Join-Path $installDir 'SmbShareManager.ico'
    $shortcut.IconLocation = "$appIcon,0"
    $shortcut.Save()
    $uninstallArguments = '-NoProfile -STA -ExecutionPolicy Bypass -File "{0}" -Uninstall' -f (Join-Path $installDir 'Setup.ps1')
    $shortcut = $shell.CreateShortcut((Join-Path $menuDir "Uninstall $appName.lnk"))
    $shortcut.TargetPath = $powershell
    $shortcut.Arguments = $uninstallArguments
    $shortcut.Save()

    $null = New-Item -Path $registryPath -Force
    $properties = @{
        DisplayName = $appName
        DisplayVersion = '1.16.0'
        Publisher = 'SMB Share Manager'
        InstallLocation = $installDir
        DisplayIcon = "$appIcon,0"
        UninstallString = "`"$powershell`" $uninstallArguments"
    }
    foreach ($key in $properties.Keys) {
        New-ItemProperty -Path $registryPath -Name $key -Value $properties[$key] -PropertyType String -Force | Out-Null
    }
    foreach ($key in @('NoModify', 'NoRepair')) {
        New-ItemProperty -Path $registryPath -Name $key -Value 1 -PropertyType DWord -Force | Out-Null
    }
    Start-ScheduledTask -TaskName $taskName
    [System.Windows.Forms.MessageBox]::Show(
        "Installed. Look for the app in the system tray (including hidden icons).`r`n`r`nRight-click its icon to open it or change Start at sign-in. You can uninstall through Windows Settings > Apps.",
        $appName) | Out-Null
} catch {
    [System.Windows.Forms.MessageBox]::Show(
        "Setup could not finish:`r`n$($_.Exception.Message)`r`n`r`nYou can rerun Install.cmd to retry. If installation was partially completed, run Setup.ps1 -Uninstall to remove app components.",
        $appName, 'OK', 'Error') | Out-Null
    exit 1
}
