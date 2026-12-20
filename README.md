# SMB Share Manager

A dependency-free Windows desktop app for sharing local folders over your LAN.
Uses the built-in Windows SMB server, with a native Windows Forms interface.

## Install and start automatically

Double-click **Install.cmd** and accept the administrator prompt. Setup installs
the app in `C:\Program Files\SMB Share Manager`, adds Start menu shortcuts, and
registers it in **Windows Settings → Apps** for uninstalling. Run `Install.cmd`
again to update an existing installation.

The app starts in the **system tray at sign-in** for the Windows account that
runs elevated setup. Right-click its tray icon to open it, toggle **Start at
sign-in**, or exit. Closing or minimizing the window keeps it in the tray.
If you supply another administrator's credentials during setup, automatic startup
is configured for that administrator's account.

Setup registers an interactive, elevated Windows scheduled task; it stores no
password and needs no UAC prompt at subsequent sign-ins. Setup also sets the
Windows Server (SMB) service to Automatic so existing shares are available at boot,
even before sign-in. The app itself is only a management interface.

## Run without installing

On Windows 10/11, double-click **Start SMB Share Manager.cmd** and accept the
administrator prompt. No Python, .NET SDK, or third-party packages needed.
Windows PowerShell 5.1 and the Windows SMB/NetSecurity modules are required.

1. Set your trusted network to **Private** in Windows Settings.
2. Click **Enable LAN access**.
3. Browse to a folder, enter a share name, and choose read-only or read/write.
4. Enter the Windows account allowed to connect; the current account is the default.
5. Click **Create share**, select it in the list, and **Copy network path**.
6. Paste that path into File Explorer on another PC on the same network.
   Authenticate with the allowed account's password, not its Windows Hello PIN.

On macOS, use Finder → Go → Connect to Server and
`smb://PC-NAME/ShareName`. Android/iOS require an SMB 3-capable file manager.
You can replace the PC name with the IPv4 address displayed in the app.

## Access and behavior

- New shares require SMB encryption (SMB 3 or later).
- Share permissions are assigned only to the account you enter.
- Existing NTFS permissions still apply. **Folder permissions...** opens Windows
  properties; use its **Security** tab if that account needs filesystem access.
  Read/write share access alone does not override a read-only folder ACL.
- Use an account with a nonempty password. A dedicated local Windows account
  is useful for sharing; create it in Windows Settings → Accounts → Other users.
  Microsoft-account sign-in can depend on your Windows configuration; a local
  account with a password is the simplest option.
- LAN access creates one inbound firewall rule for TCP 445, scoped to **Private**
  networks and **LocalSubnet**. Existing firewall rules are not edited.
- **Disable app firewall rule** disables only that rule. Other Windows firewall
  rules can still allow SMB.
- Shares persist after closing the app and after reboot. Windows runs the server;
  this PC must stay powered on and awake. Windows client editions have connection limits.
- The list includes existing non-system shares. **Stop sharing** removes a share
  after confirmation and disconnects its users; files and folder permissions remain.
- LAN access starts the Windows Server service if needed. If that service is
  disabled by Windows policy, an administrator must resolve that policy.
- No SMB1, anonymous guest access, router port forwarding, or network discovery
  changes are needed. Direct UNC paths work without the Network browsing view.

## Troubleshooting

- **Cannot connect:** check the Private network setting, LAN firewall rule, PC
  awake state, and address. Guest Wi-Fi/client isolation can block device access.
- **Access denied:** check both the account on the share and the folder's Security
  permissions. Windows may reuse cached credentials; disconnect existing mappings
  for this server before trying another account.
- **Name not found:** use `\\192.168.x.x\ShareName` with this PC's actual IP.
- **Older client fails:** the client must support SMB 3 encryption.

## Check installation

This checks prerequisites and basic validation without elevating, opening a window,
creating shares, or changing the firewall:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\SmbShareManager.ps1 -Check
```

Installer regression checks use a temporary directory and mock machine-wide
changes; they do not install the app:

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Setup.Tests.ps1
```

## Remove

For an installed copy, use **Windows Settings → Apps → SMB Share Manager →
Uninstall**, or its Start menu uninstall shortcut. Uninstall removes the app,
shortcuts, and automatic sign-in task. It preserves existing shares, firewall
settings, and the SMB service startup setting so shared folders remain available.
Stop shares and disable the app firewall rule first if you also want to stop sharing.

For a portable copy, exit from the tray and delete this folder.
To delete the app's firewall rule entirely, run in an administrator PowerShell:

```powershell
Remove-NetFirewallRule -Name 'SmbShareManager-Private-LAN'
```
