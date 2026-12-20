# SMB Share Manager

**Share folders from your Windows PC with other devices on your local network.**

SMB Share Manager is a lightweight desktop interface for Windows' built-in SMB
server. Choose a folder, select who can access it, and copy a network path—without
having to configure each share through Windows administration tools.

[**Download the Windows installer**](https://github.com/NajamKhalil/smbServer/releases/latest/download/SMB-Share-Manager-Setup-1.2.0.exe)
 · [All releases](https://github.com/NajamKhalil/smbServer/releases)
 · [Report an issue](https://github.com/NajamKhalil/smbServer/issues)

## Features

- **Easy folder sharing:** browse for a local folder and give it a share name.
- **Account-based permissions:** choose read-only or read/write access.
- **Encrypted SMB:** new shares require SMB 3 encryption.
- **LAN firewall configuration:** enable access on Private networks from the local subnet.
- **Share management:** view shares, inspect access, copy network paths, and stop sharing.
- **System tray:** keep the app out of the way and reopen it when needed.
- **Automatic startup:** app at sign-in; Windows SMB service at boot.
- **Single-file installer:** Start menu shortcuts and a Windows uninstall entry.

## Requirements

- Windows 10 or Windows 11 with Windows PowerShell 5.1, .NET Framework 4.x,
  and the built-in SMB, NetSecurity, and ScheduledTasks modules.
- Administrator access to install and manage shares.
- A trusted local network and a Windows account with a password.
- SMB 3 support on connecting devices.

No Python, .NET SDK, separate SMB server, or third-party runtime installation is needed.

## Install

1. Download **`SMB-Share-Manager-Setup-1.2.0.exe`** from the
   [latest release](https://github.com/NajamKhalil/smbServer/releases/latest).
2. Double-click the file and approve the Windows administrator prompt.
3. Confirm installation. Open the app from its **system tray icon**
   (check hidden icons) or the **Start menu**.

Setup installs to `%ProgramFiles%\SMB Share Manager`. Run a newer installer to
update an existing installation. The release includes `SHA256SUMS.txt` for
checking the download. The installer is currently unsigned, so Windows may
display an unknown-publisher or SmartScreen prompt.

### Automatic startup

Setup registers an elevated, interactive scheduled task for the account that
runs setup. It starts the app in the tray at sign-in without saving a password.
Right-click the tray icon to toggle **Start at sign-in**, open the app, or exit.
Closing or minimizing the window keeps it in the tray.

The Windows Server service starts automatically at boot, so existing shares
are available before sign-in. The management app does not need to remain open
for sharing to work. This PC must stay awake and connected to the network.

If you enter another administrator's credentials during setup, automatic app
startup is configured for that administrator's account.

## Share your first folder

1. In Windows Settings, set your trusted home network to **Private**.
2. In the app, click **Enable LAN access**.
3. **Browse** to a local folder and enter a share name, such as `Photos`.
4. Enter the allowed Windows account, such as `MY-PC\alex`.
5. Select **Read only** or **Read and write**, then click **Create share**.
6. Select the new share and click **Copy network path**.

Share permissions and the folder's existing **Security (NTFS) permissions**
both apply. Use **Folder permissions...** to open Windows properties if the
account needs filesystem access.

## Connect from another device

Connect both devices to the same local network, then use the allowed Windows
account and its **password**, not its Windows Hello PIN.

| Device | How to connect |
| --- | --- |
| Windows | Paste `\\MY-PC\Photos` into File Explorer's address bar. |
| macOS | Finder → Go → Connect to Server → `smb://MY-PC/Photos`. |
| Linux | Open `smb://MY-PC/Photos` in an SMB-capable file manager. |
| Android / iOS | Add an SMB connection in an SMB 3-capable file manager. |

If the PC name does not resolve, substitute the IPv4 address displayed in the
app, for example `\\192.168.1.20\Photos`.

## How access works

- New shares grant access to the account you enter and require SMB encryption.
- Read/write share access does not override restrictive NTFS permissions.
- A dedicated local Windows account with a nonempty password is the simplest
  option for sharing. Create one in Windows Settings → Accounts → Other users.
- **Enable LAN access** creates an inbound TCP 445 firewall rule scoped to
  **Private** networks and **LocalSubnet**. It does not change existing rules.
- **Disable app firewall rule** disables only that rule; other rules may allow SMB.
- No SMB1, anonymous guest access, router port forwarding, or network discovery
  changes are needed for direct network paths.
- The app lists existing non-system shares as well as shares it created.
- **Stop sharing** disconnects users and removes the share; it keeps the folder
  and files. Windows client editions impose simultaneous-connection limits.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Cannot connect | Private network profile, LAN firewall rule, PC awake state, and correct address. Guest Wi-Fi/client isolation can block access. |
| Access denied | Both the share account and folder Security permissions. Use the account's password, not a PIN. |
| Wrong credentials keep being used | Disconnect existing Windows mappings to this server before connecting with another account. |
| PC name not found | Connect using the PC's IPv4 address instead. |
| Older device cannot connect | The client must support SMB 3 encryption. |
| Server service cannot start | A Windows policy may have disabled it; resolve that policy with your administrator. |
| App is already running | Open it from the system tray, including hidden icons. |

## Uninstall

Use **Windows Settings → Apps → SMB Share Manager → Uninstall**, or the Start menu
uninstall shortcut. Uninstall removes the app, shortcuts, and sign-in task.
It preserves existing shares, files, firewall settings, and the SMB service's
startup setting.

To stop sharing as well, remove your shares and disable the app firewall rule
before uninstalling. To delete that firewall rule entirely, run in administrator PowerShell:

```powershell
Remove-NetFirewallRule -Name 'SmbShareManager-Private-LAN'
```

## Run from source

Clone or download this repository. Double-click **`Install.cmd`** for the
script-based installer, or **`Start SMB Share Manager.cmd`** to run without
installing. For a portable copy, exit from the tray before deleting its folder.

## Build the EXE installer

Run from the repository directory in Windows PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Installer.ps1
```

Output:

```text
dist/SMB-Share-Manager-Setup-1.2.0.exe
dist/SHA256SUMS.txt
```

The build uses the C# compiler included with Windows .NET Framework. The EXE
embeds the app, setup script, launcher, and README. It requests administrator
access, extracts its payload into a restricted temporary folder, runs setup,
and cleans up. No build-time package downloads are required.

### Checks

```powershell
# Check app prerequisites and validation without changing the system
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\SmbShareManager.ps1 -Check

# Exercise install/reinstall/uninstall with machine-wide operations mocked
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Setup.Tests.ps1

# Verify the built executable's embedded payload and version
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Installer.Tests.ps1
```

These checks do not replace installation, reboot, and cross-device testing on Windows.

## Project layout

| File | Purpose |
| --- | --- |
| `SmbShareManager.ps1` | Desktop interface, tray, and share management |
| `Setup.ps1` | Installation, startup registration, and uninstall |
| `installer/` | C# installer launcher and administrator manifest |
| `Build-Installer.ps1` | Build the standalone setup EXE and checksum |
| `tests/` | Installer and packaging regression checks |
