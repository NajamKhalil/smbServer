// SMB Share Manager | SetupLauncher.cs
// Author: Najam Khalil
// Extract the installer payload and run Windows setup.

using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Forms;

[assembly: AssemblyTitle("SMB Share Manager Setup")]
[assembly: AssemblyDescription("Install SMB Share Manager for Windows local-network folder sharing")]
[assembly: AssemblyCompany("Najam Khalil")]
[assembly: AssemblyProduct("SMB Share Manager")]
[assembly: AssemblyVersion("1.16.0.0")]
[assembly: AssemblyFileVersion("1.16.0.0")]

internal static class SetupLauncher
{
    private static readonly string[] Files = {
        "SmbShareManager.ps1", "SmbShareManager.ico", "Setup.ps1", "Start SMB Share Manager.cmd", "README.md", "BrowserAccess.ps1", "BrowserServer.cs", "MediaIndex.cs", "BrowserTls.ps1", "SharingAccount.ps1", "NetworkSetup.ps1", "Launcher.html", "Launcher.js", "WebApp.html", "WebApp.css", "WebApp.js", "OfficePreview.mjs", "PdfRenderer.mjs", "PdfWorker.mjs", "PDFJS-LICENSE.txt", "ffmpeg.exe", "FFMPEG-LICENSE.txt"
    };

    [STAThread]
    private static int Main()
    {
        Application.EnableVisualStyles();
        string staging = null;
        try
        {
            // Create the directory with its ACL atomically, before writing elevated code.
            var security = new DirectorySecurity();
            security.SetAccessRuleProtection(true, false);
            foreach (var sidType in new[] { WellKnownSidType.BuiltinAdministratorsSid, WellKnownSidType.LocalSystemSid })
            {
                security.AddAccessRule(new FileSystemAccessRule(
                    new SecurityIdentifier(sidType, null), FileSystemRights.FullControl,
                    InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                    PropagationFlags.None, AccessControlType.Allow));
            }
            staging = Path.Combine(Path.GetTempPath(), "SmbShareManager-Setup-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging, security);
            foreach (string file in Files)
            {
                using (Stream input = Assembly.GetExecutingAssembly().GetManifestResourceStream("Payload." + file))
                {
                    if (input == null) throw new InvalidDataException("Missing setup payload: " + file);
                    using (var output = new FileStream(Path.Combine(staging, file), FileMode.CreateNew, FileAccess.Write))
                        input.CopyTo(output);
                }
            }

            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                @"System32\WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File \"" + Path.Combine(staging, "Setup.ps1") + "\"");
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.WorkingDirectory = staging;
            using (Process process = Process.Start(start))
            {
                if (process == null) throw new InvalidOperationException("Could not start Windows PowerShell.");
                process.WaitForExit();
                return process.ExitCode;
            }
        }
        catch (Exception error)
        {
            MessageBox.Show("Setup could not finish:\r\n\r\n" + error.Message,
                "SMB Share Manager Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            if (staging != null && Directory.Exists(staging))
            {
                try { Directory.Delete(staging, true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }
}
