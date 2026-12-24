# SMB Share Manager

**Share folders from your Windows PC with other devices on your local network.**

SMB Share Manager is a lightweight desktop interface for Windows' built-in SMB
server. Choose a folder, select who can access it, and copy a network path—without
having to configure each share through Windows administration tools.

[**Download the Windows installer**](https://github.com/NajamKhalil/smbServer/releases/latest)
 · [All releases](https://github.com/NajamKhalil/smbServer/releases)
 · [Report an issue](https://github.com/NajamKhalil/smbServer/issues)

## Features

- **Easy folder sharing:** browse for a local folder and give it a share name.
- **Account-based permissions:** choose read-only or read/write access.
- **Username and password controls:** create a local sharing account or verify an existing account.
- **Encrypted SMB:** new shares require SMB 3 encryption.
- **HTTPS browser access:** sign in with the same SMB Windows account to browse and download.
- **In-app previews:** Word, PowerPoint, Excel, PDF, text, images, audio, and video.
- **Media libraries:** browse shared photos, videos and music in MyPhotos, MyTube, and MyMusic.
- **Automatic network setup:** detect Wi-Fi and Ethernet connections, choose your trusted network, apply Private profile and firewall settings step by step, and restore the previous settings.
- **LAN firewall configuration:** enable access on Private networks from the local subnet.
- **Share management:** view shares, inspect access, copy network paths, and stop sharing.
- **System tray:** keep the app out of the way and reopen it when needed.
- **Automatic startup:** app at sign-in; Windows SMB service at boot.
- **Single-file installer:** Start menu shortcuts and a Windows uninstall entry.

## Selecting items in MyDrive

Drag a box across files and folders in either view, or hold Ctrl (Command on Mac)
and click to toggle individual items. Shift-click selects a range in the current
sort order. Ctrl+Shift-click adds a range. Ctrl+A selects all displayed items.
Press Esc or click empty space to clear the selection.

Right-click a selected item to act on the group. Downloads are separate, with
each folder saved as a ZIP. Your browser may ask to allow multiple downloads.
Deletion requires one confirmation for the group and stops at the first error.
Items already deleted cannot be restored.

## Web previews

Right-click a file or folder, use its three-dot button, or press Shift+F10 to
see available actions. Choose **Download** to save a file directly or **Download
as ZIP** to save a folder or share with its subfolders, including empty folders.
ZIP downloads skip junctions, symbolic links and in-progress uploads. If a file
cannot be read, the download stops to avoid delivering an incomplete archive.
Delete asks for confirmation and permanently removes the
item from the PC. Only empty folders can be deleted.

Double-click a supported file, press Enter on its row, or choose **Preview**
from its menu. Browse the current filtered/sorted folder with Previous/Next or the arrow
keys; press Esc to close. Images offer Fit to screen / Actual size. PDFs have
separate page controls. The Download buttons always save the original file.

MyDrive also opens **Word (.docx), PowerPoint (.pptx), and Excel (.xlsx)**
files up to 25 MB in a read-only browser preview. No Office installation or
external document service is required. Use the arrows or the dropdown above
the document to change slides or worksheets. Page Up and Page Down also work
when the dropdown is closed and unfocused.

Word previews show text, basic formatting, tables, and embedded pictures.
Slides use a simplified layout. Excel shows populated rows and columns from
visible sheets, using saved formula results or the formula text when no result
is available. The viewer never runs macros or recalculates formulas. Complex
formatting, charts, and animations may be missing. Download the original for
editing, exact layout, older .doc/.ppt/.xls formats, encrypted files, or files
that exceed the viewer's size and complexity limits.

Other supported previews include JPEG, PNG, GIF, WebP, BMP, ICO, PDF, and TXT (UTF-8 or BOM-marked UTF-16).
Preview limits are 100 MB for images/PDFs and 2 MB for text; larger files remain
downloadable. Password-protected PDFs should be downloaded and opened locally.
PDF previews render pages rather than interactive forms or embedded scripts.
Previews use the same Windows sign-in, live SMB share permissions, and NTFS access.

PDF rendering uses bundled Mozilla PDF.js **6.5.438** (Apache-2.0;
`PDFJS-LICENSE.txt`). No CDN or Internet connection is needed at runtime.
`PdfRenderer.mjs` and `PdfWorker.mjs` are the unmodified legacy builds from the
versioned `pdfjs-dist` npm package. Advanced PDFs requiring external CMaps or
specialized image codecs may need a local PDF reader.

## Recently opened

Choose **Recent** in LAN Drive to reopen the last 20 folders, file previews
and requested downloads. The newest item appears first. Use **×** to remove
an entry or **Clear history** to forget the list. Neither action deletes files.

This browser stores names and paths locally, grouped by Windows account.
People sharing a browser profile can inspect its local storage. Reopening a
file checks the current folder listing and uses the usual access permissions.

## Favourite folders

Select a folder (or open it), then choose **Favourite folder** in the toolbar.
Open saved folders from the **Favourites** sidebar; use **×** to remove a shortcut.
Favourites are stored in this browser separately for each Windows account.
Renamed or deleted folders need their shortcuts updated; normal share and folder
permissions still apply when opening a favourite.
## Web videos

Double-click a video to play it in the viewer. MP4, M4V, WebM, OGV, OGG, and MOV
files stream directly with seeking (HTTP byte ranges). Other formats — MKV, AVI,
WMV, FLV, MPEG/TS, 3GP, and similar — are prepared on the server the first time
they are opened, then cached per Windows account:

- H.264/AAC (or MP3) video is remuxed losslessly into an MP4 container.
- Everything else is converted to WebM (VP9/Opus) while showing progress.

Conversion runs as the signed-in Windows user, so the same SMB share and NTFS
permissions apply; files the account cannot read are never processed. Converted
copies stay under `%ProgramData%\SMB Share Manager\media\<account SID>` with
permission limited to that account, administrators, and SYSTEM. Copies older than
12 hours are eligible for cleanup when conversions run. Playback starts after
conversion finishes; a stuck or unsupported file falls back to the Download button.

Video conversion uses FFmpeg, bundled in the setup EXE (LGPL build; see
`FFMPEG-LICENSE.txt`). Source runs look for `ffmpeg.exe` next to the scripts or
in `dist\ffmpeg\bin\`, then on `PATH`. No separate FFmpeg install, CDN, or
browser extension is needed; the browser must support HTML5 video (VP9 playback
is available in current Chrome, Edge, and Firefox).

## Web audio

Double-click an audio file to open playback controls with seeking and volume.
MP3, WAV, M4A/M4B, AAC, FLAC, OGG, and Opus try direct playback first.
Other supported formats (including WMA, AIFF, AMR, AC3, APE, and MKA), or formats
the browser rejects, are converted by the bundled FFmpeg to Opus audio.
Preparation progress, per-account caching, and source permission checks work
the same way as video. Unsupported or protected files can still be downloaded.
Favourites and audio playback are included in the v1.6.0 installer.

For UI regression checks, run `python tests/WebPreview.py`, open its loopback
Project files folder, then run `tests/WebPreview.Tests.js` in the browser console.
`tests/Browser.Tests.ps1` checks authenticated preview and video requests,
conversion, range handling, and permission denials using an isolated temporary
share (requires administrator approval).

## Requirements

- Windows 10 or Windows 11 with Windows PowerShell 5.1, .NET Framework 4.x,
  and the built-in SMB, NetSecurity, ScheduledTasks, LocalAccounts, and PKI modules.
- Administrator access to install and manage shares.
- A trusted local network and a Windows account with a password.
- SMB 3 support for SMB connections, or a modern web browser for browser links.

No Python, .NET SDK, separate SMB server, or third-party runtime installation is needed.

## Install

1. Download the **Windows setup EXE** from the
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

1. Connect this PC to the Wi-Fi or Ethernet network you trust.
2. In the app, click **Configure network** (or **Settings > Configure Network Automatically...**).
3. Select your trusted Wi-Fi or Ethernet connection and click **Configure automatically**.
   The dialog shows status for each step: administrator access, detection, saved
   restore point, Private network profile, SMB service, TCP 445 firewall rule,
   browser firewall rule, and final IPv4 readiness.
4. Click **+ Share folder**, then **Browse** to a local folder. Its name is filled in
   automatically; select **Edit share name** if you want a different name.
5. Enter the allowed Windows account, such as `MY-PC\alex`.
6. Select **Read only** or **Read and write**, then click **Share folder**.
7. Select the new share and choose **Copy link... > Windows network path**.

Only the selected network is changed to **Private**. Other networks, including
Public networks, stay unchanged, and the app's firewall rules allow only the local
subnet on Private networks. **Restore previous settings** in the same dialog
returns the saved network profile and the app's firewall rules to their earlier
state. If an organization policy blocks network or firewall changes, the dialog
explains which step failed; the saved restore point is kept, and Windows network
settings remain available as a fallback.

The main window lists each folder's location, share access summary, and browser
status. **Manage access** shows the individual accounts and lets you enable
browser access for that folder. **Copy link... > Browser link** becomes available
when browser access is enabled. Network controls and browser certificate export
are under **Settings**. **More... > Stop sharing (keep files)** removes a share
without deleting the folder. Refresh keeps your current selection.

Share permissions and the folder's existing **Security (NTFS) permissions**
both apply. Use **Folder permissions...** to open Windows properties if the
account needs filesystem access.

## Set a username and password

1. Open **+ Share folder**, choose a folder and select **Read only** or **Read and write**.
2. Click **Choose / create account...**.
3. Select **Create a new local sharing account**, enter a username, password, and
   password confirmation. Alternatively, choose **Use existing Windows account**
   and enter that account's current credentials.
4. Leave **Grant this account access to this folder in Windows** checked to grant the matching
   read/modify NTFS permissions. Click **Apply account**.
5. Click **Share folder**. On another device, sign in as `MY-PC\username` with
   the password you entered.

To grant access to an existing share, select it and open **Manage access**.
Choose the account and access level, then click **Set up account access...**.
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

Open `https://192.168.1.20:8443/` to see the app launcher. Replace the example IP
with your PC's address or hostname. **MyDrive** (`/Mydrive`) lists the shares
available to your account. Use **All apps** to return to the launcher.
**MyPhotos** (`/MyPhotos`) displays media from the signed-in account's MyDrive
shares and subfolders. It groups supported images and videos by local
file modification date. Search by file or folder name, filter by folder or
media type, and open an item to browse or download it. The gallery uses the
same preview limits and 5,000-entry per-folder listing limit as MyDrive.

**MyTube** (`/MyTube`) shows videos from the same shares and subfolders.
Each folder containing at least two videos directly appears under **Channels**.
Subfolders qualify independently. Select a channel to browse or autoplay just
its videos. The channel button beneath a playing video opens its folder's
channel. **All videos** also includes videos from single-video folders.
Search by file or folder name, filter by folder, or sort by date or title.
Select a video to watch it, download the original, or choose another video
from **Up next**. Turn on **Autoplay** to play through the remaining results.
Returning to **All videos** resets the queue. Videos that need conversion
use MyDrive's playback fallback.
**Watch later** and resume positions for up to 100 videos are saved in the
current browser per Windows account. Pausing or leaving a video saves your
position unless you're within five seconds of the start or end.

**MyMusic** (`/MyMusic`) finds supported audio files in MyDrive shares and
subfolders. Search by filename or folder, browse by folder, or use **Play all**
or **Shuffle** on the current results. Use **+** to add songs to the queue,
and **Queue** to jump to a track or remove a queued song. Repeat cycles
through Off, All, and One. Liked songs are saved per Windows account in
the current browser. Browsing and filtering leave playback running.

MyMusic uses a separate audio-only listing in the same index. It includes
MP3, WAV, WAVE, M4A, AAC, FLAC, OGG, OGA, Opus, WebA, WMA, AIFF, AIF, AMR,
AC3, DTS, APE, MKA, M4B, AU, CAF, and WV files. Only audio files and
subfolders count toward its 5,000-entry limit per folder. The player uses
the same local conversion fallback as MyDrive for unsupported audio.

SMB Share Manager starts one low-priority indexing worker when it loads
browser-enabled shares. It runs while the desktop app is running, including
when minimized to the tray and with every browser closed. With automatic
startup enabled it resumes after Windows sign-in. Exiting the desktop app or
turning off browser access stops indexing for the affected shares.

The worker takes turns across shares, processing one folder at a time. It
saves each completed listing and uses Windows change notifications to revisit
affected folders. It checks the tree periodically for missed changes. The scan
reads file metadata without generating thumbnails or converting media.

The launcher reuses the server's scan totals for each account and share across
page reloads and devices. A completed, current share needs only a root check.
Opening a media app loads batches from indexed folders containing matching
media. The server checks access to each folder and its parents before sending
file details. The scan bar counts indexed media. The grid fills as batches
arrive, even while other folders are still being scanned. If the index is
unavailable, direct folder listings also appear progressively.
After a server restart the worker validates SQLite listings and fills gaps.
After sign-in the launcher requests account-specific counts and polls every
two seconds while the server builds them. MyPhotos and MyTube share one traversal and MyMusic
checks audio separately. MyDrive loads the current folder on demand. Progress
counts folders checked against those discovered so far. **Saved** counts
listings stored in SQLite. **Reused** counts cache hits from memory or disk
and can overlap with saved listings. Skipped or limited folders make the scan
partial. Leaving the page stops polling. Completed saves survive a restart,
but folder permissions and timestamps still need checking.

All three media apps share a SQLite index at
`%ProgramData%\SMB Share Manager\media-index.sqlite`. The index stores
private host catalogs and separate listings for each Windows account and share.
The server uses the host catalog only to find candidate names. It checks share
and folder permissions and reads metadata as the signed-in account before
exposing listings or totals. An account scan holds a Windows token for that
pass and releases it when finished. It does not store the account password.
It uses Windows' built-in SQLite library and the protected browser configuration
directory. Reinstalling preserves the index. Uninstalling removes it.

After a restart, the server checks access
and directory timestamps before reusing each listing. Changed directories
are listed again. Background checks compare file sizes and modification
times to detect edits made while the server was offline. Visible tabs check
for updates about every 15 seconds. Windows notifications invalidate affected
listings. The apps recheck folders after 10 minutes, or about once a minute
without notifications. **Refresh** forces a fresh scan. If SQLite is unavailable,
the server falls back to in-memory caching. Records older than 90 days are
cleared when the database opens.

Browsing video tiles never starts FFmpeg. The server checks source access
before returning a previously cached thumbnail. Otherwise the browser can
show a frame from a supported video or a ready converted copy. Unsupported
clips may show a placeholder. Playback that requires conversion still uses
FFmpeg. Photo tiles use MyDrive image previews.

Existing direct links such as `https://192.168.1.20:8443/Projects/` still open
the shared folder. Keep the trailing slash on share links, especially if the
share has the same name as an app.

**A link alone grants no access.** Windows validates the same SMB username and
password on each request. The browser server impersonates that user when reading
files, so its folder permissions apply. Browser downloads remain read-only even
when the account has write access through SMB.

HTTPS uses a self-signed certificate created locally on the server PC. It is not
automatically trusted by your devices. Establish certificate trust before entering
Windows credentials; do not treat a certificate warning as a normal login step.
The certificate includes the PC name and IP addresses present when it is created.
If an IP changes, use the PC hostname covered by the certificate.

**From v1.3.1 onward:** browser links use the same Windows credentials as SMB.
There is no separate browser account selection.

- Access is opt-in per folder and read-only; no uploads, edits, or deletes.
- Each folder receives a random link. **Disable / revoke link** prevents new
  requests with that link; re-enabling generates a new link. Downloads already
  in progress may finish.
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
- **Configure network** sets only the selected trusted network to **Private** and
  creates an inbound TCP 445 firewall rule scoped to **Private** networks and
  **LocalSubnet**. It does not change existing unrelated rules or other networks.
  Previous app-related network and firewall settings can be restored from the
  same dialog.
- **Disable app firewall rule** disables only that rule; other rules may allow SMB.
- No SMB1, anonymous guest access, router port forwarding, or network discovery
  changes are needed for direct network paths.
- The app lists existing non-system shares as well as shares it created.
- **Stop sharing** disconnects users and removes the share; it keeps the folder
  and files. Windows client editions impose simultaneous-connection limits.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Cannot connect | Use **Configure network** for the trusted network, check the LAN firewall rule, PC awake state, and correct address. Guest Wi-Fi/client isolation can block access. |
| Cannot change network to Private | An organization policy may lock network or firewall settings. Review the failed step in the network dialog, use Windows network settings if allowed, or contact your network administrator. |
| Access denied | Both the share account and folder Security permissions. Use the account's password, not a PIN. |
| Wrong credentials keep being used | Disconnect existing Windows mappings to this server before connecting with another account. |
| PC name not found | Connect using the PC's IPv4 address instead. |
| Older device cannot connect | The client must support SMB 3 encryption. |
| Server service cannot start | A Windows policy may have disabled it; resolve that policy with your administrator. |
| App is already running | Open it from the system tray, including hidden icons. |
| Browser link does not open | Keep the app running, use the full HTTPS URL including its token, and check the Private LAN and TCP 8443 firewall rule. |
| Browser link returns unavailable | The file may be busy, inaccessible, or inside a symbolic link/junction. |
| Browser rejects the account | Use the same account/password that works for SMB. Check its SMB share permissions and folder Security permissions, and confirm it is enabled/unlocked. |
| Certificate warning | Trust the exported certificate on your client after checking its fingerprint. Use the hostname/IP covered by that certificate. |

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
dist/SMB-Share-Manager-Setup-1.16.0.exe
dist/SHA256SUMS.txt
```

The build uses the C# compiler included with Windows .NET Framework. The EXE
embeds the app, setup script, launcher, README, and FFmpeg. On the first build it
downloads the pinned LGPL FFmpeg archive into the git-ignored `dist/ffmpeg/`
folder, verifies its SHA-256, and extracts `ffmpeg.exe`; the binary is not stored
in the repository. The EXE requests administrator access, extracts its payload
into a restricted temporary folder, runs setup, and cleans up.

### Checks

```powershell
# Check app prerequisites and validation without changing the system
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\SmbShareManager.ps1 -Check

# Exercise install/reinstall/uninstall with machine-wide operations mocked
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Setup.Tests.ps1

# Verify trusted network setup and restore with mocked Windows commands
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\NetworkSetup.Tests.ps1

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
| `BrowserServer.cs` | HTTPS server, Windows sign-in, impersonated file access, previews, and video conversion |
| `MediaIndex.cs` | Persistent SQLite folder listings for MyPhotos, MyTube, and MyMusic |
| `OfficePreview.mjs` | Browser-based Word, PowerPoint, and Excel previews |
| `BrowserTls.ps1` | Local HTTPS certificate creation, binding, and public export |
| `SharingAccount.ps1` | Username/password controls and Windows account provisioning |
| `NetworkSetup.ps1` | Trusted Wi-Fi/Ethernet detection, Private profile/firewall setup, and restore |
| `installer/` | C# installer launcher and administrator manifest |
| `Build-Installer.ps1` | Build the standalone setup EXE and checksum |
| `tests/` | Installer and packaging regression checks |
