# SMB Share Manager

**Share folders from your Windows PC with other devices on your local network.**

SMB Share Manager is a lightweight desktop interface for Windows' built-in SMB
server. Choose a folder, select who can access it, and copy a network path—without
having to configure each share through Windows administration tools.

[**Download the Windows installer**](https://github.com/NajamKhalil/smbServer/releases/latest/download/SMB-Share-Manager-Setup-1.5.1.exe)
 · [All releases](https://github.com/NajamKhalil/smbServer/releases)
 · [Report an issue](https://github.com/NajamKhalil/smbServer/issues)

## Features

- **Easy folder sharing:** browse for a local folder and give it a share name.
- **Account-based permissions:** choose read-only or read/write access.
- **Username and password controls:** create a local sharing account or verify an existing account.
- **Encrypted SMB:** new shares require SMB 3 encryption.
- **Drive-style web interface:** list/grid views, breadcrumbs, search, sorting, and mobile layout.
- **Read/write browser access:** uploads, new folders, rename, and delete using your SMB account.
- **HTTPS browser access:** sign in with the same SMB Windows account.
- **LAN firewall configuration:** enable access on Private networks from the local subnet.
- **Share management:** view shares, inspect access, copy network paths, and stop sharing.
- **System tray:** keep the app out of the way and reopen it when needed.
- **Automatic startup:** app at sign-in; Windows SMB service at boot.
- **Single-file installer:** Start menu shortcuts and a Windows uninstall entry.

## Requirements

- Windows 10 or Windows 11 with Windows PowerShell 5.1, .NET Framework 4.x,
  and the built-in SMB, NetSecurity, ScheduledTasks, LocalAccounts, and PKI modules.
- Administrator access to install and manage shares.
- A trusted local network and a Windows account with a password.
- SMB 3 support for SMB connections, or a modern web browser for browser links.

No Python, .NET SDK, separate SMB server, or third-party runtime installation is needed.

## Install

1. Download **`SMB-Share-Manager-Setup-1.5.1.exe`** from the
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
for SMB sharing to work. Browser access requires the app to remain running
(in the tray is fine). This PC must stay awake and connected to the network.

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

## Set a username and password

1. Choose a folder and select **Read only** or **Read and write** in the main window.
2. Click **Username / password...**.
3. Select **Create a new local sharing account**, enter a username, password, and
   password confirmation. Alternatively, choose **Use existing Windows account**
   and enter that account's current credentials.
4. Leave **Grant this account folder permissions** checked to grant the matching
   read/modify NTFS permissions. Click **Apply account**.
5. Click **Create share**. On another device, sign in as `MY-PC\username` with
   the password you entered.

To grant access to an existing share, select it in the main window first, then
check **Also grant access to the existing share selected in the main window**.
This adds access for the account; it does not remove other allowed accounts.

New accounts are standard Windows users, not administrators. Windows password
policy applies. Existing passwords are verified, never reset. Passwords are
masked and are not saved in app settings, logs, links, or the repository.
Windows manages the account credentials. Use Windows account-management tools
to change a password or remove an account later.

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

## Access folders in a web browser

No SMB client is needed on the other device:

1. Create an SMB share using the app.
2. Click **Browser access...** and choose the shared folder.
3. Click **Enable / copy link**. There is no separate browser account list.
4. Click **Export HTTPS certificate** and transfer the public `.cer` file to your
   own client device. Trust that certificate using the device's certificate
   settings; compare its SHA-256 fingerprint with the one displayed by the app.
5. Open the copied link in a browser on the LAN and sign in with the same Windows
   account and password used for SMB access.

Open `https://192.168.1.20:8443` (substitute the PC's actual LAN address).
The home page lists browser-enabled shares your account can access.
If port 80 is available, typing the bare IP redirects to HTTPS automatically.
Use **Copy IP link** if your network does not resolve the PC hostname.

### Inline previews

Images (PNG, JPEG, GIF, WebP, SVG, BMP, ICO) and PDFs open directly in the
browser instead of downloading. Click a file to preview it; use **Download** in
the preview toolbar to save it. Previews respect the same Windows sign-in and
folder permissions.

**A link alone grants no access.** Windows validates the same SMB username and
password on each request. The server checks the live SMB share ACL, including
Windows group membership and Deny rules, then accesses files as the signed-in
user. Both SMB share permissions and NTFS permissions apply.

### The LAN Drive file manager

- Switch between **list and grid** views; use breadcrumbs to move between folders.
- Search filenames in the current folder and sort by name, modification date, or size.
- Double-click folders to open them; use the download button for files.
- **Upload files** or drag and drop multiple files into a writable folder.
- **New folder**, **Rename**, and **Delete** work when your Windows account has
  the necessary share and filesystem permissions.
- Uploads are streamed, limited to **1 GB per file**, and support cancellation.
  Existing filenames are never silently overwritten; rename a file before retrying.
- Delete permanently removes files or **empty folders** after confirmation.
  There is no web recycle bin. Nonempty folders must be emptied first.

To enable writes, choose **Read and write** in the Windows app and use
**Username / password...** to grant the account access to the selected share,
including matching folder permissions. A read-only SMB share remains read-only
in the browser even if NTFS permits writing. The badge reflects the share's access;
individual folder/file permissions can impose additional restrictions.

The UI is inspired by familiar cloud-drive layouts. Files stay on your PC; no
Google account, external fonts, analytics, or cloud service is used.

HTTPS uses a self-signed certificate created locally on the server PC. It is not
automatically trusted by your devices. Establish certificate trust before entering
Windows credentials; do not treat a certificate warning as a normal login step.
The certificate includes the PC name and IP addresses present when it is created.
If an IP changes, use the PC hostname covered by the certificate.

- Access is opt-in per shared folder. **Disable folder** removes it from the web
  interface. Transfers already in progress may finish.
- Only Private networks on the local subnet are allowed by the app's TCP 8443
  firewall rule. Existing firewall rules can independently permit access.
- Links persist across app restarts in a protected configuration directory at
  `%ProgramData%\SMB Share Manager`. The app restores enabled links at sign-in.
- Keep the app running in the tray. Exiting stops the web server, while SMB
  continues working.
- Stopping a share through the app revokes its browser link. Changes made outside
  the app are checked every 30 seconds. A changed folder path revokes the link.
- Symbolic links/junctions are not served. Listings show up to 5,000 entries.
- Browsers may remember Basic-auth credentials until closed; use a private window
  when testing another account.
- If port 8443 is already in use,
  close the conflicting service before enabling browser access.

## How access works

- New shares grant access to the account you enter and require SMB encryption.
- Read/write share access does not override restrictive NTFS permissions.
- A dedicated local Windows account with a nonempty password is the simplest
  option for sharing. Create one through **Username / password...**.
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
| Browser link does not open | Keep the app running, use `https://PC-NAME:8443` or the current IP, and check the Private LAN and TCP 8443 firewall rule. |
| Browser link returns unavailable | The file may be busy, inaccessible, or inside a symbolic link/junction. |
| Browser rejects the account | Use the same account/password that works for SMB. Check its SMB share permissions and folder Security permissions, and confirm it is enabled/unlocked. |
| Certificate warning | Trust the exported certificate on your client after checking its fingerprint. Use the hostname/IP covered by that certificate. |
| Upload / rename / delete denied | Check both Read and write access on the SMB share and Modify permissions on the folder. Group/Deny entries also apply. |
| Upload or rename conflicts | The destination name already exists; choose a different name. |
| Folder cannot be deleted | Delete its contents first. Nonempty folders are not recursively deleted. |

## Uninstall

Use **Windows Settings → Apps → SMB Share Manager → Uninstall**, or the Start menu
uninstall shortcut. Uninstall removes the app, shortcuts, and sign-in task.
It preserves existing SMB shares, files, SMB firewall settings, and the SMB
service's startup setting. Browser links, the browser firewall rule, and the app's
HTTPS certificate/binding are removed. Created Windows accounts and granted folder
permissions are retained, because SMB shares may still use them. Remove unused
accounts through Windows account management and remove the exported certificate
from clients' trust stores if no longer needed.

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
dist/SMB-Share-Manager-Setup-1.5.1.exe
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

# Administrator PowerShell: HTTPS and Windows sign-in integration checks
# Creates/removes a temporary account, SMB share, certificate, and HTTPS binding
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Browser.Tests.ps1

# Construct UI controls without showing windows or changing the system
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\UI.Tests.ps1
```

These checks do not replace installation, reboot, and cross-device testing on Windows.

## Project layout

| File | Purpose |
| --- | --- |
| `SmbShareManager.ps1` | Desktop interface, tray, and share management |
| `Setup.ps1` | Installation, startup registration, and uninstall |
| `BrowserAccess.ps1` | Browser controls, persistent links, and LAN firewall configuration |
| `BrowserServer.cs` | HTTPS server, Windows sign-in, and impersonated file access |
| `WebApp.html`, `WebApp.css`, `WebApp.js` | Self-contained LAN Drive browser UI |
| `BrowserTls.ps1` | Local HTTPS certificate creation, binding, and public export |
| `SharingAccount.ps1` | Username/password controls and Windows account provisioning |
| `installer/` | C# installer launcher and administrator manifest |
| `Build-Installer.ps1` | Build the standalone setup EXE and checksum |
| `tests/` | Installer and packaging regression checks |
