# SMB Share Manager | Setup.Tests.ps1
# Author: Najam Khalil
# Test installation and removal with mocked system operations.

# Run with Windows PowerShell 5.1. Exercises setup in an isolated temp directory,
# mocking machine-wide operations so no real installation or service changes occur.
$ErrorActionPreference = 'Stop'
Import-Module ScheduledTasks
Import-Module SmbShare
Import-Module NetSecurity
$root = Split-Path $PSScriptRoot -Parent
$sandbox = Join-Path $env:TEMP ('SmbShareManager-Test-' + [guid]::NewGuid())
$script:testInstall = Join-Path $sandbox 'Installed'
$script:testMenu = Join-Path $sandbox 'Menu'
$script:registeredTask = $null
$script:registry = @{}
$script:serviceStartup = $null
$script:aclChecked = $false
$script:taskStarted = $false
$script:testRegistry = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\SmbShareManager'

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Get-ScheduledTask { param($TaskName, $ErrorAction) return $script:registeredTask }
function Stop-ScheduledTask { param($TaskName) }
function Register-ScheduledTask {
    param($TaskName, $Action, $Trigger, $Principal, $Settings, $Description, [switch]$Force)
    $script:registeredTask = @{
        Action = $Action; Trigger = $Trigger; Principal = $Principal; Settings = $Settings
    }
}
function Unregister-ScheduledTask { param($TaskName, $Confirm) $script:registeredTask = $null }
function Start-ScheduledTask { param($TaskName) $script:taskStarted = $true }
function Get-CimInstance { param($ClassName, $Filter) return @() }
function Set-Service { param($Name, $StartupType) $script:serviceStartup = $StartupType }
function Start-Service { param($Name) }
function Get-NetFirewallRule { param($Name, $ErrorAction) return $null }
function Remove-NetFirewallRule { param($Name) throw 'Unexpected real firewall removal.' }
function Set-Acl {
    param($LiteralPath, $AclObject)
    Assert $AclObject.AreAccessRulesProtected 'Installation ACL must be protected.'
    $rules = $AclObject.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier])
    Assert ($rules.Count -eq 3) 'Expected administrators, SYSTEM, and users ACLs.'
    $users = @($rules | Where-Object { $_.IdentityReference.Value -eq 'S-1-5-32-545' })
    $expected = [System.Security.AccessControl.FileSystemRights]::ReadAndExecute -bor
        [System.Security.AccessControl.FileSystemRights]::Synchronize
    Assert ($users.Count -eq 1 -and $users[0].FileSystemRights -eq $expected) 'Users must not have write access.'
    $script:aclChecked = $true
}
function New-Item {
    param($Path, $ItemType, [switch]$Force)
    if ($Path -eq $script:testRegistry) { return }
    Microsoft.PowerShell.Management\New-Item @PSBoundParameters
}
function New-ItemProperty {
    param($Path, $Name, $Value, $PropertyType, [switch]$Force)
    Assert ($Path -eq $script:testRegistry) 'Unexpected registry write.'
    $script:registry[$Name] = $Value
}
function Test-Path {
    param($Path, $LiteralPath, $PathType)
    if ($Path -eq $script:testRegistry) { return $script:registry.Count -gt 0 }
    Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
}
function Remove-Item {
    param($Path, $LiteralPath, [switch]$Recurse, [switch]$Force)
    if ($Path -eq $script:testRegistry) { $script:registry.Clear(); return }
    Microsoft.PowerShell.Management\Remove-Item @PSBoundParameters
}

try {
    $source = Get-Content (Join-Path $root 'Setup.ps1') -Raw
    # Replace only message-box expressions; never display interactive dialogs in tests.
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
    $dialogs = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
        $node.Extent.Text.StartsWith('[System.Windows.Forms.MessageBox]::Show(')
    }, $true) | Sort-Object { $_.Extent.StartOffset } -Descending
    foreach ($dialog in $dialogs) {
        $extent = $dialog.Extent
        $source = $source.Remove($extent.StartOffset, $extent.EndOffset - $extent.StartOffset).Insert($extent.StartOffset, "'Yes'")
    }
    $source = $source.Replace(
        '$principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)', '$true')
    $source = $source.Replace('$installDir = Join-Path $env:ProgramFiles $appName', '$installDir = $script:testInstall')
    $source = $source.Replace("Join-Path `$env:ProgramData 'SMB Share Manager\browser.json'", "Join-Path `$script:testInstall 'browser.json'")
    $source = $source.Replace("Join-Path `$env:ProgramData 'SMB Share Manager\https.json'", "Join-Path `$script:testInstall 'https.json'")
    $source = $source.Replace(
        '$menuDir = Join-Path ([Environment]::GetFolderPath(''CommonPrograms'')) $appName', '$menuDir = $script:testMenu')
    $source = $source.Replace('$PSScriptRoot', ("'" + $root.Replace("'", "''") + "'"))
    $source = $source.Replace('exit 0', 'return').Replace('exit 1', 'throw "Mocked setup failed: $($_.Exception.Message) $($_.ScriptStackTrace)"')
    $setup = [scriptblock]::Create($source)
    & $setup
    Assert $script:aclChecked 'Installer did not apply secure directory permissions.'
    Assert $script:taskStarted 'Installer did not start the sign-in task.'
    Assert ($script:serviceStartup -eq 'Automatic') 'SMB service must start at boot.'
    Assert ($script:registeredTask.Principal.LogonType -eq 3) 'Task must use an interactive token.'
    Assert ($script:registeredTask.Principal.RunLevel -eq 1) 'Task must run elevated.'
    Assert ($script:registeredTask.Action.Arguments -like '*-StartMinimized') 'Startup must open in the tray.'
    Assert ($script:registeredTask.Settings.ExecutionTimeLimit -eq 'PT0S') 'Task must not expire after three days.'
    Assert ($script:registry.DisplayVersion -eq '1.16.0') 'Uninstall registration missing.'
    Assert (Test-Path -LiteralPath (Join-Path $script:testMenu 'SMB Share Manager.lnk')) 'Start menu shortcut missing.'
    $iconPath = Join-Path $script:testInstall 'SmbShareManager.ico'
    Assert (Test-Path -LiteralPath $iconPath) 'Application icon missing.'
    Assert ($script:registry.DisplayIcon -eq "$iconPath,0") 'Installed Apps icon is incorrect.'
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $script:testMenu 'SMB Share Manager.lnk'))
    Assert ($link.IconLocation.Replace(', ', ',') -eq "$iconPath,0") 'Shortcut icon is incorrect.'
    Assert (Test-Path -LiteralPath (Join-Path $script:testInstall 'SmbShareManager.ps1')) 'App was not copied.'
    Assert (Test-Path -LiteralPath (Join-Path $script:testInstall 'MediaIndex.cs')) 'Media index code was not installed.'
    Assert (Test-Path -LiteralPath (Join-Path $script:testInstall 'NetworkSetup.ps1')) 'Network setup code was not installed.'
    $indexFile = Join-Path $script:testInstall 'media-index.sqlite'
    Set-Content -LiteralPath $indexFile -Value 'index fixture'
    & $setup
    Assert (Test-Path -LiteralPath $indexFile) 'Reinstall removed the media index.'
    Assert ($script:registry.Count -eq 8) 'Reinstall did not preserve registration.'
    Set-Content -LiteralPath (Join-Path $script:testInstall 'keep.txt') -Value 'User file'
    & $setup -Uninstall
    Assert ($null -eq $script:registeredTask) 'Uninstall left the startup task behind.'
    Assert ($script:registry.Count -eq 0) 'Uninstall left its registry entry behind.'
    Assert (-not (Test-Path -LiteralPath $script:testMenu)) 'Uninstall left shortcuts behind.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $script:testInstall 'SmbShareManager.ps1'))) 'Uninstall left the app behind.'
    Assert (Test-Path -LiteralPath (Join-Path $script:testInstall 'keep.txt')) 'Uninstall removed unrelated files.'
    Assert (-not (Test-Path -LiteralPath $indexFile)) 'Uninstall left the media index behind.'
    Assert (-not (Test-Path -LiteralPath $iconPath)) 'Uninstall left the app icon behind.'
    Write-Output 'PASS: install, protected ACL, startup configuration, shortcuts, reinstall, and uninstall.'
} finally {
    if (Microsoft.PowerShell.Management\Test-Path -LiteralPath $sandbox) {
        Microsoft.PowerShell.Management\Remove-Item -LiteralPath $sandbox -Recurse -Force
    }
}
