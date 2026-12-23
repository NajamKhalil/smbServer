// SMB Share Manager | BrowserServer.cs
// Author: Najam Khalil
// Serve the web apps and authenticated file and media requests.

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32.SafeHandles;
using System.Web.Script.Serialization;

public sealed class BrowserGrant
{
    public string Name;
    public string Root;
}

internal static class SharePermissions
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ShareInfo
    {
        public string Name;
        public uint Type;
        public string Remark;
        public uint Permissions, MaxUses, CurrentUses;
        public string Path, Password;
        public uint Reserved;
        public IntPtr Descriptor;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Mapping { public uint Read, Write, Execute, All; }
    [DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
    private static extern int NetShareGetInfo(string server, string name, int level, out IntPtr buffer);
    [DllImport("netapi32.dll")]
    private static extern int NetApiBufferFree(IntPtr buffer);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AccessCheck(IntPtr descriptor, IntPtr token, uint desired, ref Mapping mapping,
        IntPtr privileges, ref uint length, out uint granted, out bool allowed);

    public static bool Allows(BrowserGrant grant, bool write)
    {
        using (var identity = WindowsIdentity.GetCurrent())
        {
            IntPtr buffer = IntPtr.Zero;
            try
            {
                // Query metadata as the service, then evaluate Windows' live share
                // DACL against the signed-in user's token (including groups/denies).
                int result;
                using (WindowsIdentity.Impersonate(IntPtr.Zero))
                    result = NetShareGetInfo(null, grant.Name, 502, out buffer);
                if (result != 0 || buffer == IntPtr.Zero) return false;
                var info = (ShareInfo)Marshal.PtrToStructure(buffer, typeof(ShareInfo));
                if (!String.Equals(System.IO.Path.GetFullPath(info.Path).TrimEnd('\\'),
                    System.IO.Path.GetFullPath(grant.Root).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
                    return false;
                var map = new Mapping { Read = 0x120089, Write = 0x120116, Execute = 0x1200A0, All = 0x1F01FF };
                uint length = 4096, granted;
                bool allowed;
                IntPtr privileges = Marshal.AllocHGlobal((int)length);
                try
                {
                    return AccessCheck(info.Descriptor, identity.Token, write ? map.Write : map.Read,
                        ref map, privileges, ref length, out granted, out allowed) && allowed;
                }
                finally { Marshal.FreeHGlobal(privileges); }
            }
            finally { if (buffer != IntPtr.Zero) NetApiBufferFree(buffer); }
        }
    }
}

internal sealed class MediaJob
{
    public string Key;
    public volatile string Output;
    public volatile string State = "working";
    public volatile int Percent;
    public volatile string Message = "Preparing media\u2026";
    public DateTime Started = DateTime.UtcNow;
    public WindowsIdentity Identity;
}

// Converts share videos that the browser cannot play into a cached MP4 (lossless
// remux of H.264) or WebM (VP9) copy. FFmpeg runs with the signed-in user's
// token through CreateProcessWithTokenW, because CreateProcess ignores thread
// impersonation; the service account never reads the user's files with its own
// privileges.
internal static class MediaTools
{
    private const int MaxJobs = 3;
    private const int MaxMinutes = 180;
    private const int StatusDllInitFailed = unchecked((int)0xC0000142);
    private static readonly object Sync = new object();
    private static readonly Dictionary<string, MediaJob> Jobs = new Dictionary<string, MediaJob>(StringComparer.OrdinalIgnoreCase);
    private static readonly List<IntPtr> Running = new List<IntPtr>();
    private static readonly Regex DurationRx = new Regex(@"Duration:\s*(\d+):(\d\d):(\d\d(?:\.\d+)?)", RegexOptions.Compiled);
    private static readonly Regex VideoRx = new Regex(@"Stream #\d+:\d+.*?Video:\s*([A-Za-z0-9_]+)", RegexOptions.Compiled);
    private static readonly Regex AudioRx = new Regex(@"Stream #\d+:\d+.*?Audio:\s*([A-Za-z0-9_]+)", RegexOptions.Compiled);
    private static readonly Regex TimeRx = new Regex(@"out_time_(?:us|ms)=(\d+)", RegexOptions.Compiled);
    private static string appDirectory;
    private static string ffmpeg;
    private static bool searched;
    private static string cacheRoot;
    private static readonly Dictionary<string, DateTime> LastCleanup = new Dictionary<string, DateTime>();

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct StartupInfo
    {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInformation
    {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateProcessWithTokenW(IntPtr token, uint logonFlags, string applicationName,
        StringBuilder commandLine, uint creationFlags, IntPtr environment, string currentDirectory,
        ref StartupInfo startupInfo, out ProcessInformation processInfo);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool DuplicateTokenEx(IntPtr existingToken, uint desiredAccess, IntPtr attributes,
        int impersonationLevel, int tokenType, out IntPtr newToken);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CreatePipe(out IntPtr readPipe, out IntPtr writePipe, IntPtr attributes, uint size);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr process, out int exitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool TerminateProcess(IntPtr process, uint exitCode);

    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    public static void SetAppDirectory(string directory)
    {
        lock (Sync) { appDirectory = directory; ffmpeg = null; searched = false; }
    }

    public static string FFmpegPath()
    {
        lock (Sync)
        {
            if (searched) return ffmpeg;
            searched = true;
            var candidates = new List<string>();
            if (!String.IsNullOrEmpty(appDirectory))
            {
                candidates.Add(Path.Combine(appDirectory, "ffmpeg.exe"));
                // Source checkouts keep the downloaded build under dist\ffmpeg.
                candidates.Add(Path.Combine(appDirectory, "dist", "ffmpeg", "bin", "ffmpeg.exe"));
            }
            string path = Environment.GetEnvironmentVariable("PATH");
            if (path != null)
                foreach (string part in path.Split(';'))
                {
                    string trimmed = part.Trim().Trim('"');
                    if (trimmed.Length > 0) candidates.Add(Path.Combine(trimmed, "ffmpeg.exe"));
                }
            foreach (string candidate in candidates)
            {
                try { if (File.Exists(candidate)) { ffmpeg = candidate; break; } }
                catch (ArgumentException) { }
                catch (IOException) { }
            }
            return ffmpeg;
        }
    }

    public static MediaJob Start(string input, string sid, string tool, Func<WindowsIdentity> logon)
    {
        var info = new FileInfo(input);
        string key = Key(input, info.Length, info.LastWriteTimeUtc.Ticks);
        string id = sid + "|" + key;
        lock (Sync)
        {
            MediaJob existing;
            if (Jobs.TryGetValue(id, out existing))
            {
                if (existing.State == "working" || existing.State == "error") return existing;
                if (existing.Output != null && File.Exists(existing.Output)) return existing;
                Jobs.Remove(id);
            }
            int working = 0;
            foreach (MediaJob item in Jobs.Values) if (item.State == "working") working++;
            var job = new MediaJob { Key = key };
            if (working >= MaxJobs)
            {
                job.State = "error";
                job.Message = "Several media files are already being prepared. Wait a moment and try again.";
                return job;
            }
            // Media requests authenticate with a network logon token, which cannot
            // start a process; ask for an interactive logon token for the worker.
            job.Identity = logon();
            if (job.Identity == null) throw new UnauthorizedAccessException("Windows could not sign in with that account and password.");
            Jobs[id] = job;
            MediaJob queued = job;
            // Do not flow the request thread's impersonation into the worker: the
            // worker sets up the cache folder as the service account, then launches
            // FFmpeg with the captured user token.
            using (ExecutionContext.SuppressFlow())
                ThreadPool.QueueUserWorkItem(delegate { Prepare(queued, input, sid, tool); });
            return job;
        }
    }

    // Converted copies are kept per Windows account, so each lookup is scoped to
    // the signed-in user's SID.
    public static string OutputFor(string input, string sid)
    {
        string key;
        try
        {
            var info = new FileInfo(input);
            key = Key(input, info.Length, info.LastWriteTimeUtc.Ticks);
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
        lock (Sync)
        {
            MediaJob job;
            if (!Jobs.TryGetValue(sid + "|" + key, out job)) return null;
            if (job.State != "ready" || job.Output == null || !File.Exists(job.Output)) return null;
            return job.Output;
        }
    }

    public static void Stop()
    {
        lock (Sync)
        {
            foreach (IntPtr process in Running) TerminateProcess(process, 1);
            Running.Clear();
        }
    }

    private static void Prepare(MediaJob job, string input, string sid, string tool)
    {
        string part = null;
        try
        {
            string directory = UserDirectory(sid);
            Cleanup(directory);
            double duration;
            string video, audio;
            if (!Probe(job.Identity, tool, input, out duration, out video, out audio))
            {
                job.Message = "This file has no supported audio or video stream.";
                return;
            }
            // H.264 in a container the browser rejects (MKV, AVI, TS) only needs a
            // container change; everything else is re-encoded to VP9/Opus WebM.
            bool remux = video == "h264" && (audio == null || audio == "aac" || audio == "mp3");
            bool audioOnly = video == null;
            string extension = audioOnly ? ".opus" : remux ? ".mp4" : ".webm";
            part = Path.Combine(directory, job.Key + ".part" + extension);
            if (File.Exists(part)) File.Delete(part);
            var errors = new StringBuilder();
            bool timedOut;
            int exitCode = RunTool(job.Identity, tool, Arguments(remux, audioOnly, input, part),
                delegate(string line)
                {
                    if (duration <= 0) return;
                    Match match = TimeRx.Match(line);
                    if (!match.Success) return;
                    long microseconds;
                    if (!Int64.TryParse(match.Groups[1].Value, out microseconds)) return;
                    int percent = (int)Math.Min(99, microseconds / (duration * 10000));
                    if (percent > job.Percent) job.Percent = percent;
                },
                delegate(string line) { lock (errors) { if (errors.Length < 4000) errors.AppendLine(line); } },
                MaxMinutes * 60000, out timedOut);
            if (timedOut)
            {
                job.Message = "This media file took too long to prepare. Download it to play it locally.";
                return;
            }
            if (exitCode != 0 || !File.Exists(part))
            {
                job.Message = Failure(errors.ToString());
                return;
            }
            string output = Path.Combine(directory, job.Key + extension);
            if (File.Exists(output)) File.Delete(output);
            File.Move(part, output);
            part = null;
            job.Output = output;
            job.Percent = 100;
            job.State = "ready";
        }
        catch (Exception error)
        {
            job.Message = "This media file could not be prepared. " + error.Message;
        }
        finally
        {
            if (job.State != "ready") job.State = "error";
            if (part != null)
                try { File.Delete(part); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            if (job.Identity != null)
                try { job.Identity.Dispose(); } catch (ObjectDisposedException) { }
        }
    }

    private static string Failure(string errors)
    {
        string text = errors.Trim();
        if (text.Length > 300) text = text.Substring(text.Length - 300);
        return "This media file could not be prepared. Download it to play it locally." +
            (text.Length == 0 ? "" : " (" + text.Replace("\r", " ").Replace("\n", " ").Trim() + ")");
    }

    private static bool Probe(WindowsIdentity identity, string tool, string input,
        out double duration, out string video, out string audio)
    {
        duration = 0;
        video = null;
        audio = null;
        var text = new StringBuilder();
        bool timedOut;
        RunTool(identity, tool, "-hide_banner -nostdin -protocol_whitelist file -i \"" + input + "\"",
            null, delegate(string line) { lock (text) { if (text.Length < 200000) text.AppendLine(line); } },
            30000, out timedOut);
        if (timedOut) return false;
        string output;
        lock (text) output = text.ToString();
        Match match = DurationRx.Match(output);
        if (match.Success)
            duration = Int32.Parse(match.Groups[1].Value) * 3600 + Int32.Parse(match.Groups[2].Value) * 60 +
                Double.Parse(match.Groups[3].Value, System.Globalization.CultureInfo.InvariantCulture);
        Match videoMatch = VideoRx.Match(output);
        if (videoMatch.Success) video = videoMatch.Groups[1].Value.ToLowerInvariant();
        Match audioMatch = AudioRx.Match(output);
        if (audioMatch.Success) audio = audioMatch.Groups[1].Value.ToLowerInvariant();
        // Audio files may include an attached cover image. Treat that as artwork,
        // not as a video track requiring a video conversion.
        if (videoMatch.Success && output.Substring(videoMatch.Index).Split('\n')[0].Contains("(attached pic)"))
            video = null;
        return video != null || audio != null;
    }

    private static string Arguments(bool remux, bool audioOnly, string input, string output)
    {
        if (audioOnly)
            return "-nostdin -hide_banner -loglevel warning -nostats -progress pipe:1 -y -protocol_whitelist file -i \"" + input +
                "\" -map 0:a:0 -vn -sn -dn -c:a libopus -b:a 128k -ac 2 -f opus \"" + output + "\"";
        string common = "-nostdin -hide_banner -loglevel warning -nostats -progress pipe:1 -y -protocol_whitelist file -i \"" + input +
            "\" -map 0:V:0 -map 0:a:0? -sn -dn ";
        if (remux) return common + "-c copy -movflags +faststart -f mp4 \"" + output + "\"";
        return common + "-c:v libvpx-vp9 -pix_fmt yuv420p -crf 34 -b:v 0 -row-mt 1 -deadline realtime -cpu-used 8 " +
            "-vf scale=trunc(iw/2)*2:trunc(ih/2)*2 -c:a libopus -b:a 128k -ac 2 -f webm \"" + output + "\"";
    }

    // Start FFmpeg with an explicit user token. Thread impersonation alone is not
    // enough: CreateProcess uses the service's primary token.
    private static int RunTool(WindowsIdentity identity, string tool, string arguments,
        Action<string> onOutput, Action<string> onError, int timeoutMs, out bool timedOut)
    {
        IntPtr token = IntPtr.Zero;
        try
        {
            if (!DuplicateTokenEx(identity.Token, 0x02000000, IntPtr.Zero, 2, 1, out token))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            int exitCode;
            // DLL initialization happens before FFmpeg can report an error on
            // stderr. Preparing its desktop after a failed launch is too late.
            using (var desktop = new MediaDesktop(token))
                ExecuteTool(token, desktop.Name, tool, arguments, onOutput, onError, timeoutMs, out timedOut, out exitCode);
            if (exitCode == StatusDllInitFailed)
                throw new Win32Exception(exitCode, "Windows could not initialize FFmpeg (0xc0000142).");
            return exitCode;
        }
        finally
        {
            if (token != IntPtr.Zero) CloseHandle(token);
        }
    }

    private static void ExecuteTool(IntPtr token, string desktop, string tool, string arguments,
        Action<string> onOutput, Action<string> onError, int timeoutMs, out bool timedOut, out int exitCode)
    {
        timedOut = false;
        exitCode = -1;
        IntPtr inRead = IntPtr.Zero, inWrite = IntPtr.Zero;
        IntPtr outRead = IntPtr.Zero, outWrite = IntPtr.Zero;
        IntPtr errRead = IntPtr.Zero, errWrite = IntPtr.Zero;
        IntPtr ownedProcess = IntPtr.Zero, ownedThread = IntPtr.Zero;
        var readers = new List<Thread>();
        try
        {
            if (!CreatePipe(out inRead, out inWrite, IntPtr.Zero, 0) ||
                !CreatePipe(out outRead, out outWrite, IntPtr.Zero, 0) ||
                !CreatePipe(out errRead, out errWrite, IntPtr.Zero, 0))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            // Only the child ends may be inherited but all three ends are made
            // inheritable here; the parent closes its copies right after start.
            SetHandleInformation(inRead, 1, 1);
            SetHandleInformation(inWrite, 1, 0);
            SetHandleInformation(outRead, 1, 0);
            SetHandleInformation(outWrite, 1, 1);
            SetHandleInformation(errRead, 1, 0);
            SetHandleInformation(errWrite, 1, 1);
            var startup = new StartupInfo();
            startup.cb = Marshal.SizeOf(typeof(StartupInfo));
            startup.lpDesktop = desktop;
            startup.dwFlags = 0x100;
            startup.hStdInput = inRead;
            startup.hStdOutput = outWrite;
            startup.hStdError = errWrite;
            var command = new StringBuilder("\"" + tool + "\" " + arguments);
            ProcessInformation process;
            if (!CreateProcessWithTokenW(token, 0, tool, command, 0x08000000, IntPtr.Zero, null, ref startup, out process))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            ownedProcess = process.hProcess;
            ownedThread = process.hThread;
            CloseHandle(inRead); inRead = IntPtr.Zero;
            CloseHandle(inWrite); inWrite = IntPtr.Zero;
            CloseHandle(outWrite); outWrite = IntPtr.Zero;
            CloseHandle(errWrite); errWrite = IntPtr.Zero;
            readers.Add(StartReader(outRead, onOutput)); outRead = IntPtr.Zero;
            readers.Add(StartReader(errRead, onError)); errRead = IntPtr.Zero;
            lock (Sync) Running.Add(ownedProcess);
            uint wait = WaitForSingleObject(ownedProcess, timeoutMs < 0 ? 0xFFFFFFFF : (uint)timeoutMs);
            if (wait != 0)
            {
                timedOut = true;
                TerminateProcess(ownedProcess, 1);
                WaitForSingleObject(ownedProcess, 5000);
            }
            GetExitCodeProcess(ownedProcess, out exitCode);
            foreach (Thread reader in readers) reader.Join(2000);
        }
        finally
        {
            foreach (Thread reader in readers) { try { if (!reader.Join(200)) reader.Abort(); } catch (ThreadStateException) { } }
            if (ownedProcess != IntPtr.Zero)
            {
                lock (Sync) Running.Remove(ownedProcess);
                CloseHandle(ownedProcess);
            }
            if (ownedThread != IntPtr.Zero) CloseHandle(ownedThread);
            if (inRead != IntPtr.Zero) CloseHandle(inRead);
            if (inWrite != IntPtr.Zero) CloseHandle(inWrite);
            if (outRead != IntPtr.Zero) CloseHandle(outRead);
            if (outWrite != IntPtr.Zero) CloseHandle(outWrite);
            if (errRead != IntPtr.Zero) CloseHandle(errRead);
            if (errWrite != IntPtr.Zero) CloseHandle(errWrite);
        }
    }

    private static Thread StartReader(IntPtr handle, Action<string> callback)
    {
        var stream = new FileStream(new SafeFileHandle(handle, true), FileAccess.Read, 4096, false);
        var thread = new Thread(delegate()
        {
            try
            {
                using (var reader = new StreamReader(stream, new UTF8Encoding(false)))
                {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                        if (callback != null) callback(line);
                }
            }
            catch (IOException) { }
            catch (ObjectDisposedException) { }
        });
        thread.IsBackground = true;
        thread.Start();
        return thread;
    }

    // The caller keeps the source open under impersonation until the response is sent.
    // Browsing a grid must never launch a process or log on interactively.
    // Preserve existing per-account thumbnails from earlier installations.
    public static string CachedThumbnail(string input, string sid)
    {
        string directory;
        using (WindowsIdentity.Impersonate(IntPtr.Zero)) directory = UserDirectory(sid);
        var info = new FileInfo(input);
        string output = Path.Combine(directory, Key(input, info.Length, info.LastWriteTimeUtc.Ticks) + ".thumb");
        return File.Exists(output) ? output : null;
    }

    private static string Key(string path, long length, long ticks)
    {
        using (var sha = SHA256.Create())
        {
            byte[] hash = sha.ComputeHash(Encoding.UTF8.GetBytes(path.ToLowerInvariant() + "|" + length + "|" + ticks));
            var text = new StringBuilder();
            foreach (byte value in hash) text.Append(value.ToString("x2"));
            return text.ToString();
        }
    }

    // Each Windows account gets its own cache folder so converted copies are never
    // exposed to another signed-in user.
    private static string UserDirectory(string sid)
    {
        string root;
        lock (Sync)
        {
            if (cacheRoot == null)
                cacheRoot = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                    "SMB Share Manager", "media");
            root = cacheRoot;
        }
        string directory = Path.Combine(root, sid);
        if (Directory.Exists(directory)) return directory;
        var security = new DirectorySecurity();
        security.SetAccessRuleProtection(true, false);
        foreach (var wellKnown in new[] { WellKnownSidType.BuiltinAdministratorsSid, WellKnownSidType.LocalSystemSid })
            security.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(wellKnown, null),
                FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                PropagationFlags.None, AccessControlType.Allow));
        security.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(sid), FileSystemRights.Modify,
            InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
        Directory.CreateDirectory(directory, security);
        return directory;
    }

    private static void Cleanup(string directory)
    {
        lock (Sync)
        {
            DateTime last;
            if (LastCleanup.TryGetValue(directory, out last) && DateTime.UtcNow - last < TimeSpan.FromMinutes(30)) return;
            LastCleanup[directory] = DateTime.UtcNow;
        }
        DateTime now = DateTime.UtcNow;
        foreach (string file in Directory.GetFiles(directory))
        {
            try
            {
                string name = Path.GetFileName(file);
                bool partial = name.Contains(".part.");
                if (now - File.GetLastWriteTimeUtc(file) > TimeSpan.FromHours(partial ? 1 : name.EndsWith(".thumb") ? 720 : 12)) File.Delete(file);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}

// Media workers use a private desktop, never the user's interactive desktop.
// Scope window station access to the worker logon, not the whole account.
internal sealed class MediaDesktop : IDisposable
{
    private const int SeWindowObject = 7;
    private const uint DaclSecurityInformation = 0x00000004;
    private const uint ReadControl = 0x00020000;
    private const uint WriteDac = 0x00040000;
    // READ_CONTROL, WINSTA_ENUMDESKTOPS, READATTRIBUTES and ACCESSGLOBALATOMS.
    private const int WinstaAccessMask = 0x00020023;
    private static readonly object Sync = new object();
    private static readonly Dictionary<string, int> Counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
    private readonly SecurityIdentifier logon;
    private IntPtr station, desktop;
    private bool acquired;
    public readonly string Name;

    [DllImport("user32.dll")]
    private static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll")]
    private static extern IntPtr GetThreadDesktop(uint threadId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetUserObjectInformation(IntPtr obj, int index, StringBuilder info, uint length, out uint needed);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr OpenWindowStation(string name, bool inherit, uint access);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateDesktopEx(string name, IntPtr device, IntPtr mode, uint flags,
        uint access, IntPtr attributes, uint heapKB, IntPtr reserved);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetThreadDesktop(IntPtr desktop);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(IntPtr token, int info, IntPtr buffer, int size, out int required);
    [DllImport("user32.dll")]
    private static extern bool CloseWindowStation(IntPtr handle);
    [DllImport("user32.dll")]
    private static extern bool CloseDesktop(IntPtr handle);
    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern uint GetSecurityInfo(IntPtr handle, int objectType, uint securityInfo,
        out IntPtr owner, out IntPtr group, out IntPtr dacl, out IntPtr sacl, out IntPtr descriptor);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern uint SetSecurityInfo(IntPtr handle, int objectType, uint securityInfo,
        IntPtr owner, IntPtr group, IntPtr dacl, IntPtr sacl);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool ConvertSecurityDescriptorToStringSecurityDescriptor(IntPtr descriptor, uint revision,
        uint securityInfo, out IntPtr text, out uint length);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool ConvertStringSecurityDescriptorToSecurityDescriptor(string text, uint revision,
        out IntPtr descriptor, IntPtr size);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetSecurityDescriptorDacl(IntPtr descriptor, out bool present, out IntPtr dacl, out bool defaulted);
    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);

    private static SecurityIdentifier LogonSid(IntPtr token)
    {
        // TokenLogonSid returns a TOKEN_GROUPS with one SID_AND_ATTRIBUTES.
        const int TokenLogonSid = 28;
        int size;
        GetTokenInformation(token, TokenLogonSid, IntPtr.Zero, 0, out size);
        if (size == 0) throw new Win32Exception(Marshal.GetLastWin32Error());
        IntPtr buffer = Marshal.AllocHGlobal(size);
        try
        {
            if (!GetTokenInformation(token, TokenLogonSid, buffer, size, out size))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (Marshal.ReadInt32(buffer) != 1) throw new Win32Exception("Missing FFmpeg logon SID.");
            return new SecurityIdentifier(Marshal.ReadIntPtr(buffer, IntPtr.Size));
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    public MediaDesktop(IntPtr token)
    {
        logon = LogonSid(token);
        string stationName = ObjectName(GetProcessWindowStation());
        string desktopName = "SmbMedia-" + Guid.NewGuid().ToString("N");
        Name = stationName + "\\" + desktopName;
        try
        {
            IntPtr original = GetThreadDesktop(GetCurrentThreadId());
            if (original == IntPtr.Zero) throw new Win32Exception("Worker desktop unavailable.");
            // READ_CONTROL and WRITE_DAC require DESKTOP_READOBJECTS and
            // DESKTOP_WRITEOBJECTS. Creation also requires DESKTOP_CREATEWINDOW.
            desktop = CreateDesktopEx(desktopName, IntPtr.Zero, IntPtr.Zero, 0,
                ReadControl | WriteDac | 0x83, IntPtr.Zero, 1024, IntPtr.Zero);
            if (desktop == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (GetThreadDesktop(GetCurrentThreadId()) != original && !SetThreadDesktop(original))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            Modify(desktop, 0x000200C7, logon, true);

            station = OpenWindowStation(stationName, false, ReadControl | WriteDac);
            if (station == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
            lock (Sync)
            {
                int count;
                if (Counts.TryGetValue(logon.Value, out count) || Modify(station, WinstaAccessMask, logon, true))
                {
                    Counts[logon.Value] = count + 1;
                    acquired = true;
                }
            }
        }
        catch { Dispose(); throw; }
    }

    public void Dispose()
    {
        try
        {
            if (acquired)
            {
                lock (Sync)
                {
                    acquired = false;
                    if (--Counts[logon.Value] == 0)
                    {
                        Counts.Remove(logon.Value);
                        Modify(station, WinstaAccessMask, logon, false);
                    }
                }
            }
        }
        finally
        {
            if (desktop != IntPtr.Zero) { CloseDesktop(desktop); desktop = IntPtr.Zero; }
            if (station != IntPtr.Zero) { CloseWindowStation(station); station = IntPtr.Zero; }
        }
    }

    private static string ObjectName(IntPtr handle)
    {
        if (handle == IntPtr.Zero) throw new Win32Exception("The desktop is not available.");
        var buffer = new StringBuilder(256);
        uint needed;
        if (!GetUserObjectInformation(handle, 2, buffer, (uint)(buffer.Capacity * 2), out needed))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        return buffer.ToString();
    }

    private static bool Modify(IntPtr handle, int accessMask, SecurityIdentifier sid, bool add)
    {
        if (handle == IntPtr.Zero) throw new Win32Exception("The desktop is not available.");
        IntPtr owner, group, dacl, sacl, descriptor;
        uint result = GetSecurityInfo(handle, SeWindowObject, DaclSecurityInformation,
            out owner, out group, out dacl, out sacl, out descriptor);
        if (result != 0) throw new Win32Exception((int)result);
        string sddl;
        try
        {
            IntPtr text;
            uint length;
            if (!ConvertSecurityDescriptorToStringSecurityDescriptor(descriptor, 1, DaclSecurityInformation, out text, out length))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            try { sddl = Marshal.PtrToStringUni(text); }
            finally { LocalFree(text); }
        }
        finally { LocalFree(descriptor); }
        var security = new RawSecurityDescriptor(sddl);
        var acl = security.DiscretionaryAcl as RawAcl;
        if (acl == null) throw new Win32Exception("The desktop security descriptor is invalid.");
        bool changed = false;
        if (add)
        {
            for (int i = 0; i < acl.Count; i++)
            {
                CommonAce existing = acl[i] as CommonAce;
                if (existing != null && existing.AceQualifier == AceQualifier.AccessAllowed &&
                    (existing.AceFlags & AceFlags.InheritOnly) == 0 &&
                    (existing.AccessMask & accessMask) == accessMask && existing.SecurityIdentifier.Equals(sid))
                    return false;
            }
            acl.InsertAce(acl.Count, new CommonAce(AceFlags.None, AceQualifier.AccessAllowed,
                accessMask, sid, false, null));
            changed = true;
        }
        else
        {
            for (int i = acl.Count - 1; i >= 0; i--)
            {
                CommonAce existing = acl[i] as CommonAce;
                if (existing != null && existing.AceQualifier == AceQualifier.AccessAllowed &&
                    existing.AccessMask == accessMask && existing.SecurityIdentifier.Equals(sid))
                {
                    acl.RemoveAce(i);
                    changed = true;
                }
            }
        }
        if (!changed) return false;
        var updated = new RawSecurityDescriptor(ControlFlags.DiscretionaryAclPresent, null, null, null, acl);
        string updatedSddl = updated.GetSddlForm(AccessControlSections.Access);
        IntPtr updatedDescriptor;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptor(updatedSddl, 1, out updatedDescriptor, IntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        try
        {
            bool present, defaulted;
            IntPtr updatedDacl;
            if (!GetSecurityDescriptorDacl(updatedDescriptor, out present, out updatedDacl, out defaulted) || !present)
                throw new Win32Exception("The desktop security descriptor is invalid.");
            result = SetSecurityInfo(handle, SeWindowObject, DaclSecurityInformation,
                IntPtr.Zero, IntPtr.Zero, updatedDacl, IntPtr.Zero);
            if (result != 0) throw new Win32Exception((int)result);
        }
        finally { LocalFree(updatedDescriptor); }
        return true;
    }
}

public static class WindowsSignIn
{
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LogonUser(string name, string domain, string password,
        int logonType, int provider, out IntPtr token);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    public static WindowsIdentity Authenticate(string account, string password)
    {
        return SignIn(account, password, 3);
    }

    // A network logon token can impersonate the user for file access but cannot
    // start a process; FFmpeg needs a real logon token for the same credentials.
    public static WindowsIdentity AuthenticateInteractive(string account, string password)
    {
        return SignIn(account, password, 2);
    }

    private static WindowsIdentity SignIn(string account, string password, int logonType)
    {
        if (String.IsNullOrWhiteSpace(account) || String.IsNullOrEmpty(password))
            throw new UnauthorizedAccessException("Enter a Windows username and password.");
        string name = account.Trim();
        string domain = Environment.MachineName;
        int separator = name.IndexOf('\\');
        if (separator >= 0)
        {
            domain = name.Substring(0, separator);
            if (domain == ".") domain = Environment.MachineName;
            name = name.Substring(separator + 1);
        }
        else if (name.IndexOf('@') >= 0) domain = null;
        IntPtr token;
        if (!LogonUser(name, domain, password, logonType, 0, out token))
            throw new UnauthorizedAccessException("Windows could not sign in with that account and password.");
        try { return new WindowsIdentity(token); }
        finally { CloseHandle(token); }
    }
}

public sealed class WebFolderServer : IDisposable
{
    // Snapshots are scoped to one account and one share. Watchers only invalidate
    // results; enumeration still runs on the authenticated request thread.
    private sealed class LibraryEntry
    {
        public string name;
        public string url;
        public bool directory;
        public long? size;
        public string modified;
    }

    private sealed class FolderSnapshot
    {
        public List<LibraryEntry> Entries;
        public bool Truncated;
        public bool Incomplete;
        public string Version = Guid.NewGuid().ToString("N");
        [ScriptIgnore]
        public DateTime Created = DateTime.UtcNow;
        [ScriptIgnore]
        public string Stamp;
        [ScriptIgnore]
        public bool Saved;
    }

    private sealed class LibraryIndex : IDisposable
    {
        private readonly FileSystemWatcher watcher;
        private readonly MediaIndexStore store;
        private readonly string scope;
        private bool disposed;
        private readonly Dictionary<string, FolderSnapshot> folders =
            new Dictionary<string, FolderSnapshot>(StringComparer.OrdinalIgnoreCase);
        // Keep only counts and child paths for launcher checks. Full listings
        // can exceed the in-memory entry limit and still be available in SQLite.
        private sealed class Counts
        {
            public DateTime Checked;
            public bool Saved, Limited;
            public int Files, Videos;
            public readonly List<string> Children = new List<string>();
        }
        private readonly Dictionary<string, Counts> counts =
            new Dictionary<string, Counts>(StringComparer.OrdinalIgnoreCase);
        private object summary;
        private string summaryRoot;
        private DateTime summaryExpires;
        // Only folders reachable from this account's root can enter a feed.
        // Replace the arrays as a unit so page readers never hold the index
        // lock while checking permissions or reading SQLite.
        private string[] mediaPaths = new string[0], videoPaths = new string[0];
        public string[] FeedPaths(bool videosOnly)
        {
            lock (folders) return videosOnly ? videoPaths : mediaPaths;
        }
        public volatile bool Complete;

        public object Summary(string root)
        {
            lock (folders)
            {
                if (Failed || disposed) return null;
                if (summary != null && summaryRoot == root && DateTime.UtcNow < summaryExpires)
                    return summary;
                Complete = false;
                int done = 0, missing = 0, saved = 0, limited = 0, files = 0, videos = 0;
                var media = new List<string>();
                var clips = new List<string>();
                var pending = new Stack<string>();
                pending.Push(root);
                DateTime oldest = DateTime.UtcNow;
                while (pending.Count != 0)
                {
                    Counts item;
                    string path = pending.Pop();
                    if (!counts.TryGetValue(path, out item))
                    {
                        missing++;
                        continue;
                    }
                    done++;
                    if (item.Checked < oldest) oldest = item.Checked;
                    if (item.Saved) saved++;
                    if (item.Limited) limited++;
                    files += item.Files;
                    videos += item.Videos;
                    if (item.Files > 0) media.Add(path);
                    if (item.Videos > 0) clips.Add(path);
                    foreach (string child in item.Children) pending.Push(child);
                }
                mediaPaths = media.ToArray();
                videoPaths = clips.ToArray();
                if (done == 0) return null;
                summaryRoot = root;
                summaryExpires = oldest.AddMinutes(10);
                bool recheck = summaryExpires <= DateTime.UtcNow;
                Complete = !recheck && missing == 0;
                summary = new { done = done, total = done + missing, saved = saved, limited = limited,
                    files = files, videos = videos, recheck = recheck };
                return summary;
            }
        }

        private long revision;
        private int count;
        public volatile bool Failed;
        public volatile LibraryIndex Catalog;
        public bool Machine;
        public volatile bool Scanning;
        public DateTime RetryAfter;
        private readonly HashSet<string> dirty = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public string[] TakeChanges()
        {
            lock (folders)
            {
                var paths = new List<string>(dirty);
                dirty.Clear();
                return paths.ToArray();
            }
        }
        public bool Known(string path)
        {
            lock (folders) return counts.ContainsKey(path);
        }
        public FolderSnapshot Peek(string path, string stamp)
        {
            lock (folders)
            {
                FolderSnapshot value;
                if (Failed || disposed) return null;
                if (folders.TryGetValue(path, out value) && value.Stamp == stamp) return value;
                // Large catalogs can exceed the RAM limit. Validate names from
                // disk before combining them with a path under another account.
                return counts.ContainsKey(path) ? ReadStored(path, "", stamp) : null;
            }
        }
        public readonly string Id = Guid.NewGuid().ToString("N");
        public long Revision { get { lock (folders) return revision; } }

        public LibraryIndex(string root, string scope, MediaIndexStore store)
        {
            this.scope = scope;
            this.store = store;
            watcher = new FileSystemWatcher(root);
            watcher.IncludeSubdirectories = true;
            watcher.NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName |
                NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.Security | NotifyFilters.Attributes;
            watcher.Created += Changed;
            watcher.Deleted += Changed;
            watcher.Changed += Changed;
            watcher.Renamed += delegate(object sender, RenamedEventArgs e) {
                Invalidate(e.OldFullPath);
                Invalidate(e.FullPath);
            };
            watcher.Error += delegate { lock (folders) {
                Failed = true;
                Clear();
                if (store != null) store.ForgetShare(scope);
            } };
            try { watcher.EnableRaisingEvents = true; }
            catch { watcher.Dispose(); throw; }
        }

        private void Changed(object sender, FileSystemEventArgs e) { Invalidate(e.FullPath); }
        private void Invalidate(string path)
        {
            lock (folders)
            {
                if (disposed) return;
                revision++;
                // A moved directory or changed inherited ACL affects descendants.
                if (counts.ContainsKey(path) || folders.ContainsKey(path))
                {
                    string prefix = path + Path.DirectorySeparatorChar;
                    var descendants = new HashSet<string>(counts.Keys, StringComparer.OrdinalIgnoreCase);
                    descendants.UnionWith(folders.Keys);
                    foreach (string child in descendants)
                        if (child.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) Forget(child);
                    Forget(path);
                }
                string parent = Path.GetDirectoryName(path);
                Forget(parent);
                if (Machine && parent != null) dirty.Add(parent);
            }
        }
        private void Forget(string path)
        {
            if (path == null) return;
            summary = null;
            counts.Remove(path);
            Remove(path);
            if (store != null) store.Forget(scope, path.ToUpperInvariant());
        }
        private void Remove(string path)
        {
            FolderSnapshot old;
            if (path == null || !folders.TryGetValue(path, out old)) return;
            count -= old.Entries.Count;
            folders.Remove(path);
        }
        private void Clear() { folders.Clear(); counts.Clear(); summary = null; count = 0; revision++; }
        public static string Stamp(string path)
        {
            var directory = new DirectoryInfo(path);
            return directory.CreationTimeUtc.Ticks + ":" + directory.LastWriteTimeUtc.Ticks;
        }

        private static JavaScriptSerializer Serializer()
        {
            return new JavaScriptSerializer { MaxJsonLength = 8 * 1024 * 1024 };
        }

        public FolderSnapshot Get(string path, string url, string stamp)
        {
            return Load(path, url, stamp, false);
        }

        private FolderSnapshot ReadStored(string path, string url, string stamp)
        {
            if (store == null) return null;
            string json = store.Read(scope, path.ToUpperInvariant(), stamp);
            if (json == null) return null;
            try
            {
                var result = Serializer().Deserialize<FolderSnapshot>(json);
                if (result == null || result.Entries == null || result.Entries.Count > 5000) return null;
                foreach (var entry in result.Entries)
                {
                    if (entry == null || String.IsNullOrEmpty(entry.name)) return null;
                    ValidateName(entry.name);
                    entry.url = url + Uri.EscapeDataString(entry.name) + (entry.directory ? "/" : "");
                }
                result.Stamp = stamp;
                result.Saved = true;
                return result;
            }
            catch (ArgumentException) { return null; }
            catch (InvalidOperationException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        public FolderSnapshot Load(string path, string url, string stamp, bool background)
        {
            lock (folders)
            {
                if (Failed || disposed) return null;
                FolderSnapshot result;
                if (folders.TryGetValue(path, out result) && result.Stamp == stamp &&
                    DateTime.UtcNow - result.Created < TimeSpan.FromMinutes(10)) return result;
                result = ReadStored(path, url, stamp);
                if (result == null) return null;
                if (background)
                {
                    // A single low-priority worker validates restored metadata.
                    // Never enqueue a thread-pool work item per folder at login.
                    if (!CurrentMetadata(path, result)) { Forget(path); return null; }
                }
                Remember(path, result);
                if (!background) VerifyMetadata(path, result);
                return result;
            }
        }

        private static bool CurrentMetadata(string path, FolderSnapshot snapshot)
        {
            foreach (var item in snapshot.Entries)
            {
                if (item.directory) continue;
                var file = new FileInfo(Path.Combine(path, item.name));
                if (!file.Exists || (file.Attributes & FileAttributes.ReparsePoint) != 0 ||
                    file.Length != item.size || file.LastWriteTimeUtc.ToString("o") != item.modified)
                    return false;
            }
            return true;
        }

        // In-place edits can leave the directory timestamp untouched. Check
        // indexed files without delaying the restored listing or walking the tree.
        private void VerifyMetadata(string path, FolderSnapshot snapshot)
        {
            if (snapshot.Entries.Count == 0) return;
            var identity = WindowsIdentity.GetCurrent();
            using (ExecutionContext.SuppressFlow())
                ThreadPool.QueueUserWorkItem(delegate {
                    using (identity)
                    {
                        try
                        {
                            using (identity.Impersonate())
                            using (var locks = new DirectoryLocks(path, true))
                            {
                                if (!CurrentMetadata(path, snapshot)) Expire(path, snapshot);
                            }
                        }
                        catch (IOException) { Expire(path, snapshot); }
                        catch (UnauthorizedAccessException) { Expire(path, snapshot); }
                        catch (System.Security.SecurityException) { Expire(path, snapshot); }
                    }
                });
        }
        private void Expire(string path, FolderSnapshot snapshot)
        {
            lock (folders)
            {
                FolderSnapshot current;
                if (disposed || (folders.TryGetValue(path, out current) && current != snapshot)) return;
                Forget(path);
                revision++;
            }
        }
        private void Remember(string path, FolderSnapshot value)
        {
            summary = null;
            if (counts.Count >= 100000) counts.Clear();
            var totals = new Counts { Checked = value.Created, Saved = value.Saved, Limited = value.Truncated };
            foreach (var entry in value.Entries)
            {
                if (entry.directory) totals.Children.Add(Path.Combine(path, entry.name));
                else
                {
                    totals.Files++;
                    if (LibraryVideo.IsMatch(Path.GetExtension(entry.name))) totals.Videos++;
                }
            }
            counts[path] = totals;
            Remove(path);
            if (count + value.Entries.Count > 50000 || folders.Count >= 10000) return;
            folders[path] = value;
            count += value.Entries.Count;
        }
        public void Put(string path, long before, string stamp, FolderSnapshot value)
        {
            lock (folders)
            {
                if (Failed || disposed) return;
                if (before != revision || stamp != Stamp(path))
                {
                    if (Machine) dirty.Add(path);
                    return;
                }
                value.Stamp = stamp;
                if (store != null)
                    value.Saved = store.Save(scope, path.ToUpperInvariant(), stamp, Serializer().Serialize(value));
                Remember(path, value);
            }
        }
        public void Dispose()
        {
            lock (folders) disposed = true;
            watcher.Dispose();
        }
    }

    // One worker serves all shares round-robin. Host jobs have no user token.
    // Account projections retain a duplicated network token for one pass only.
    private sealed class ScanJob : IDisposable
    {
        public BrowserGrant Grant;
        public bool Audio, Full;
        public LibraryIndex Index;
        public WindowsIdentity Identity;
        public int Generation;
        public DateTime Next, ValidateAccess;
        public readonly Queue<string> Pending = new Queue<string>();
        public void Dispose()
        {
            if (Identity != null) Identity.Dispose();
            Index.Scanning = false;
        }
    }

    private readonly Queue<ScanJob> work = new Queue<ScanJob>();
    private readonly Dictionary<string, LibraryIndex> catalogs = new Dictionary<string, LibraryIndex>();
    private Thread scanner;
    private volatile bool stopping;
    private int generation;

    private static string CatalogKey(BrowserGrant grant, bool audio)
    {
        return (audio ? "catalog-audio|" : "catalog-visual|") + grant.Name + "|" + grant.Root;
    }

    private void StartCatalog(BrowserGrant grant, bool audio)
    {
        string key = CatalogKey(grant, audio);
        try
        {
            string root = Resolve(grant.Root, new string[0]);
            using (var held = new DirectoryLocks(root, true))
            {
                var index = new LibraryIndex(root, key, mediaIndex) { Machine = true };
                catalogs.Add(key, index);
                work.Enqueue(new ScanJob { Grant = grant, Index = index, Audio = audio, Generation = generation });
            }
        }
        catch (Exception e)
        {
            if (!ScanError(e)) throw;
        }
    }

    private static bool ScanError(Exception e)
    {
        return e is IOException || e is UnauthorizedAccessException || e is ArgumentException ||
            e is Win32Exception || e is System.Security.SecurityException || e is InvalidOperationException ||
            e is NotSupportedException;
    }

    private void QueueAccount(BrowserGrant grant, bool audio, LibraryIndex index)
    {
        lock (sync)
        {
            if (stopping || scanner == null || index.Scanning || index.Failed ||
                DateTime.UtcNow < index.RetryAfter || !indexes.ContainsValue(index)) return;
            var job = new ScanJob { Grant = grant, Index = index, Audio = audio, Generation = generation,
                Identity = WindowsIdentity.GetCurrent(), Full = true };
            job.Pending.Enqueue(Path.GetFullPath(grant.Root));
            index.Scanning = true;
            work.Enqueue(job);
            Monitor.PulseAll(sync);
        }
    }

    private void ScanLoop()
    {
        while (!stopping)
        {
            ScanJob job = null;
            lock (sync)
            {
                for (int n = work.Count; n > 0; --n)
                {
                    var candidate = work.Dequeue();
                    if (candidate.Next <= DateTime.UtcNow) { job = candidate; break; }
                    work.Enqueue(candidate);
                }
                if (job == null) { Monitor.Wait(sync, 500); continue; }
            }
            bool more = false;
            try
            {
                if (job.Identity == null) more = ScanStep(job);
                else using (job.Identity.Impersonate()) more = ScanStep(job);
            }
            catch (Exception e)
            {
                // A disconnected volume, access change or malformed path must
                // not terminate the tray application or block other shares.
                Trace.TraceWarning("Media indexing paused: " + e.GetType().Name);
                job.Next = DateTime.UtcNow.AddSeconds(30);
                more = job.Identity == null;
            }
            lock (sync)
            {
                if (stopping || job.Generation != generation) job.Dispose();
                else if (job.Index.Failed && job.Identity == null)
                {
                    job.Dispose();
                    job.Index.Dispose();
                    catalogs.Remove(CatalogKey(job.Grant, job.Audio));
                    StartCatalog(job.Grant, job.Audio);
                }
                else if (more) work.Enqueue(job);
                else
                {
                    job.Index.RetryAfter = DateTime.UtcNow.AddSeconds(30);
                    job.Dispose();
                }
            }
            Thread.Sleep(8);
        }
    }

    private bool ScanStep(ScanJob job)
    {
        LibraryIndex index = job.Index;
        if (index.Failed) return false;
        string root = Path.GetFullPath(job.Grant.Root);
        if (job.Identity == null && job.Pending.Count == 0)
        {
            string[] changed = index.TakeChanges();
            job.Full = DateTime.UtcNow >= job.ValidateAccess;
            if (job.Full)
            {
                job.Pending.Enqueue(root);
                job.ValidateAccess = DateTime.UtcNow.AddMinutes(10);
            }
            else foreach (string path in changed) job.Pending.Enqueue(path);
            if (job.Pending.Count == 0) { job.Next = DateTime.UtcNow.AddSeconds(1); return true; }
        }
        if (job.Identity != null && DateTime.UtcNow >= job.ValidateAccess)
        {
            if (!SharePermissions.Allows(job.Grant, false)) return false;
            job.ValidateAccess = DateTime.UtcNow.AddSeconds(10);
        }
        string folder = job.Pending.Dequeue();
        string prefix = root.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        if (!String.Equals(folder, root, StringComparison.OrdinalIgnoreCase) &&
            !folder.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return true;
        try
        {
            using (var held = new DirectoryLocks(folder, true))
            {
                string url = ShareUrl(job.Grant);
                if (folder.Length > prefix.Length)
                    foreach (string part in folder.Substring(prefix.Length).Split(Path.DirectorySeparatorChar))
                        url += Uri.EscapeDataString(part) + "/";
                long before = index.Revision;
                string stamp = LibraryIndex.Stamp(folder);
                var listing = index.Load(folder, url, stamp, true);
                if (listing == null)
                {
                    listing = ReadListing(folder, url, true, job.Audio, index.Catalog, stamp);
                    index.Put(folder, before, stamp, listing);
                }
                foreach (var entry in listing.Entries)
                {
                    if (!entry.directory) continue;
                    string child = Path.Combine(folder, entry.name);
                    if (job.Full || !index.Known(child)) job.Pending.Enqueue(child);
                }
            }
        }
        catch (Exception e) { if (!ScanError(e)) throw; }
        return job.Identity == null || job.Pending.Count != 0;
    }

    private readonly Dictionary<string, LibraryIndex> indexes = new Dictionary<string, LibraryIndex>();
    private LibraryIndex IndexFor(BrowserGrant grant, bool audioOnly)
    {
        string key = WindowsIdentity.GetCurrent().User.Value + "|" + grant.Name + "|" + grant.Root;
        // Keep existing photo/video listings intact across upgrades.
        if (audioOnly) key += "|audio";
        lock (sync)
        {
            LibraryIndex index;
            if (indexes.TryGetValue(key, out index))
            {
                if (!index.Failed)
                {
                    LibraryIndex source;
                    catalogs.TryGetValue(CatalogKey(grant, audioOnly), out source);
                    index.Catalog = source;
                    return index;
                }
                index.Dispose();
                indexes.Remove(key);
            }
            if (indexes.Count >= 32) return null;
            LibraryIndex catalog;
            catalogs.TryGetValue(CatalogKey(grant, audioOnly), out catalog);
            try { return indexes[key] = new LibraryIndex(grant.Root, key, mediaIndex) { Catalog = catalog }; }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            catch (ArgumentException) { return null; }
            catch (Win32Exception) { return null; }
        }
    }
    private void ClearIndexes()
    {
        generation++;
        while (work.Count != 0) work.Dequeue().Dispose();
        foreach (LibraryIndex catalog in catalogs.Values) catalog.Dispose();
        catalogs.Clear();
        foreach (LibraryIndex index in indexes.Values) index.Dispose();
        indexes.Clear();
    }

    // Bundle small, already indexed subfolders into the first response. A cache
    // miss or a denied folder falls back to the normal per-folder request.
    private static List<object> CachedChildren(LibraryIndex index, string root, FolderSnapshot first, bool summary)
    {
        var results = new List<object>();
        var pending = new Queue<KeyValuePair<string, FolderSnapshot>>();
        pending.Enqueue(new KeyValuePair<string, FolderSnapshot>(root, first));
        int checks = 24, remaining = 1000 - first.Entries.Count;
        while (pending.Count > 0 && remaining > 0)
        {
            var parent = pending.Dequeue();
            foreach (var child in parent.Value.Entries)
            {
                if (!child.directory) continue;
                if (checks-- <= 0) return results;
                try
                {
                    string path = Resolve(parent.Key, new[] { child.name });
                    using (var locks = new DirectoryLocks(path, true))
                    {
                        var cached = index.Get(path, child.url, LibraryIndex.Stamp(path));
                        if (cached == null || cached.Entries.Count > remaining) continue;
                        remaining -= cached.Entries.Count;
                        results.Add(LibraryListing(child.url, cached, true, summary, null));
                        pending.Enqueue(new KeyValuePair<string, FolderSnapshot>(path, cached));
                    }
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                catch (ArgumentException) { }
            }
        }
        return results;
    }

    // The launcher only needs child folders and counts. Avoid transferring
    // filenames, thumbnails or file contents just to display scan progress.
    private static object LibraryListing(string url, FolderSnapshot snapshot, bool reused, bool summary, List<object> folders)
    {
        var entries = snapshot.Entries;
        int files = 0, videos = 0;
        if (summary)
        {
            entries = new List<LibraryEntry>();
            foreach (var item in snapshot.Entries)
            {
                if (item.directory) { entries.Add(item); continue; }
                files++;
                if (LibraryVideo.IsMatch(Path.GetExtension(item.name))) videos++;
            }
        }
        return new { url = url, entries = entries, truncated = snapshot.Truncated, version = snapshot.Version,
            saved = snapshot.Saved, reused = reused, files = files, videos = videos, folders = folders };
    }
    private readonly HttpListener listener = new HttpListener();
    private MediaIndexStore mediaIndex;
    public bool OpenMediaIndex(string directory)
    {
        if (mediaIndex == null) mediaIndex = MediaIndexStore.Open(directory);
        return mediaIndex != null;
    }
    private readonly object sync = new object();
    private Dictionary<string, BrowserGrant> grants = new Dictionary<string, BrowserGrant>(StringComparer.OrdinalIgnoreCase);
    private int active;
    private int httpsPort;
    private string redirectPrefix;
    private readonly Dictionary<string, byte[]> assets = new Dictionary<string, byte[]>();
    private readonly string csrf;
    private const long MaxUpload = 1024L * 1024 * 1024;
    [ThreadStatic] private static string requestAccount;
    [ThreadStatic] private static string requestPassword;

    public WebFolderServer()
    {
        byte[] bytes = new byte[32];
        using (var random = RandomNumberGenerator.Create()) random.GetBytes(bytes);
        csrf = Convert.ToBase64String(bytes);
    }

    public void LoadAssets(string directory)
    {
        foreach (string name in new[] { "Launcher.html", "Launcher.js", "WebApp.html", "WebApp.css", "WebApp.js", "OfficePreview.mjs", "PdfRenderer.mjs", "PdfWorker.mjs" })
            assets[name] = File.ReadAllBytes(Path.Combine(directory, name));
        MediaTools.SetAppDirectory(directory);
    }

    public void SetRedirect(IPAddress address, int port)
    {
        if (redirectPrefix != null)
        {
            listener.Prefixes.Remove(redirectPrefix);
            redirectPrefix = null;
        }
        if (address == null) return;
        string prefix = "http://" + address + ":" + port + "/";
        listener.Prefixes.Add(prefix);
        redirectPrefix = prefix;
    }
    public bool IsRunning { get { return listener.IsListening; } }

    public void Update(BrowserGrant[] values)
    {
        var next = new Dictionary<string, BrowserGrant>(StringComparer.OrdinalIgnoreCase);
        foreach (var value in values) next[value.Name] = value;
        lock (sync)
        {
            bool changed = grants.Count != next.Count;
            foreach (var pair in next)
            {
                BrowserGrant previous;
                if (!grants.TryGetValue(pair.Key, out previous) || previous.Root != pair.Value.Root ||
                    previous.Name != pair.Value.Name) { changed = true; break; }
            }
            grants = next;
            if (!stopping)
            {
                if (changed) ClearIndexes();
                foreach (BrowserGrant grant in next.Values)
                {
                    if (!catalogs.ContainsKey(CatalogKey(grant, false))) StartCatalog(grant, false);
                    if (!catalogs.ContainsKey(CatalogKey(grant, true))) StartCatalog(grant, true);
                }
                if (scanner == null && next.Count > 0)
                {
                    scanner = new Thread(ScanLoop) { IsBackground = true,
                        Name = "SMB media index", Priority = ThreadPriority.BelowNormal };
                    using (ExecutionContext.SuppressFlow()) scanner.Start();
                }
                Monitor.PulseAll(sync);
            }
        }
    }

    public void Start(int port)
    {
        httpsPort = port;
        listener.Prefixes.Add("https://+:" + port + "/");
        // Decode RFC 7617 UTF-8 credentials below. HttpListener's built-in Basic
        // decoder uses the Windows legacy code page and corrupts Unicode passwords.
        listener.AuthenticationSchemes = AuthenticationSchemes.Anonymous;
        listener.Start();
        var thread = new Thread(Accept);
        thread.IsBackground = true;
        thread.Start();
    }

    private void Accept()
    {
        while (listener.IsListening)
        {
            HttpListenerContext context;
            try { context = listener.GetContext(); }
            catch (HttpListenerException) { return; }
            catch (ObjectDisposedException) { return; }
            if (Interlocked.Increment(ref active) > 8)
            {
                Interlocked.Decrement(ref active);
                HandleRequest(context, true);
                continue;
            }
            ThreadPool.QueueUserWorkItem(delegate {
                try { HandleRequest(context, false); }
                finally { Interlocked.Decrement(ref active); }
            });
        }
    }

    // Reject Windows path aliases as well as URL traversal. Resolve again per request.
    public static string Resolve(string root, string[] parts)
    {
        root = Path.GetFullPath(root);
        string candidate = root;
        CheckEntry(candidate);
        foreach (string part in parts)
        {
            if (part.Length == 0) continue;
            ValidateName(part);
            candidate = Path.Combine(candidate, part);
            CheckEntry(candidate);
        }
        return candidate;
    }

    private static void ValidateName(string name)
    {
        if (String.IsNullOrWhiteSpace(name) || name.Length > 255 || name == "." || name == ".." ||
            name.EndsWith(".") || name.EndsWith(" ") || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
            name.IndexOf('/') >= 0 || name.IndexOf('\\') >= 0 || name.IndexOf(':') >= 0 ||
            name.StartsWith(".smb-upload-", StringComparison.OrdinalIgnoreCase))
            throw new UnauthorizedAccessException();
        string stem = name.Split('.')[0].ToUpperInvariant();
        if (stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" ||
            System.Text.RegularExpressions.Regex.IsMatch(stem, @"^(COM|LPT)[0-9\u00b9\u00b2\u00b3]$"))
            throw new UnauthorizedAccessException();
    }

    private static void CheckEntry(string path)
    {
        // Check ancestors too: a configured root itself can be inside a junction.
        for (string current = Path.GetFullPath(path); current != null; current = Path.GetDirectoryName(current))
        {
            if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                throw new UnauthorizedAccessException();
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle handle, StringBuilder path, uint length, uint flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string name, uint access, uint sharing,
        IntPtr security, uint creation, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle file, int kind, IntPtr info, uint size);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct RenameInfo
    {
        public uint Replace;
        public IntPtr Root;
        public uint Length;
        public char Name;
    }

    private static void RenameHandle(SafeFileHandle handle, string destination)
    {
        byte[] name = Encoding.Unicode.GetBytes(destination);
        int offset = (int)Marshal.OffsetOf(typeof(RenameInfo), "Name");
        int size = offset + name.Length;
        IntPtr info = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.Copy(new byte[size], 0, info, size);
            Marshal.WriteInt32(info, (int)Marshal.OffsetOf(typeof(RenameInfo), "Length"), name.Length);
            Marshal.Copy(name, 0, IntPtr.Add(info, offset), name.Length);
            if (!SetFileInformationByHandle(handle, 3, info, (uint)size)) ThrowFileError();
        }
        finally { Marshal.FreeHGlobal(info); }
    }

    private static void DeleteHandle(SafeFileHandle handle)
    {
        IntPtr info = Marshal.AllocHGlobal(1);
        try
        {
            Marshal.WriteByte(info, 1);
            if (!SetFileInformationByHandle(handle, 4, info, 1)) ThrowFileError();
        }
        finally { Marshal.FreeHGlobal(info); }
    }

    private static void ThrowFileError()
    {
        int error = Marshal.GetLastWin32Error();
        if (error == 5) throw new UnauthorizedAccessException();
        throw new IOException("The item already exists, is in use, or the folder is not empty.", new Win32Exception(error));
    }

    private static SafeFileHandle OpenForChange(string path)
    {
        var file = CreateFile(path, 0x10080, 3, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
        try
        {
            if (file.IsInvalid) ThrowFileError();
            VerifyOpenedPath(file, path);
            CheckEntry(path);
            return file;
        }
        catch { file.Dispose(); throw; }
    }

    private sealed class DirectoryLocks : IDisposable
    {
        private readonly List<SafeFileHandle> handles = new List<SafeFileHandle>();
        public DirectoryLocks(string path, bool requireListing = false, string listFrom = null)
        {
            var chain = new List<string>();
            for (string current = Path.GetFullPath(path); current != null; current = Path.GetDirectoryName(current))
                chain.Insert(0, current);
            try
            {
                foreach (string directory in chain)
                {
                    // Disallow renames while enumerating: no FILE_SHARE_DELETE.
                    // Request FILE_LIST_DIRECTORY for the target even on cache hits.
                    bool list = requireListing && (directory == chain[chain.Count - 1] ||
                        (listFrom != null && directory.Length >= listFrom.Length));
                    var handle = CreateFile(directory, list ? 0x81u : 0x80u,
                        3, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
                    handles.Add(handle);
                    if (handle.IsInvalid) throw new UnauthorizedAccessException();
                    VerifyOpenedPath(handle, directory);
                    CheckEntry(directory);
                }
            }
            catch { Dispose(); throw; }
        }
        public void Dispose() { foreach (var handle in handles) handle.Dispose(); }
    }

    private static void VerifyOpenedPath(SafeFileHandle handle, string expected)
    {
        var buffer = new StringBuilder(32768);
        uint count = GetFinalPathNameByHandle(handle, buffer, (uint)buffer.Capacity, 0);
        if (count == 0 || count >= buffer.Capacity) throw new UnauthorizedAccessException();
        // Verify the actual opened file, not just a pre-open path check.
        string finalPath = buffer.ToString();
        if (!finalPath.StartsWith(@"\\?\", StringComparison.Ordinal) ||
            !String.Equals(finalPath.Substring(4).TrimEnd('\\'), Path.GetFullPath(expected).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            throw new UnauthorizedAccessException();
    }

    private static string Html(string value) { return WebUtility.HtmlEncode(value); }

    // Both the listener and pool threads must survive a disconnected client.
    // Abort can itself throw if HTTP.sys has already dropped the connection.
    private void HandleRequest(HttpListenerContext context, bool busy)
    {
        try
        {
            if (busy) context.Response.StatusCode = 503;
            else Serve(context);
            context.Response.Close();
        }
        catch (Exception)
        {
            try { context.Response.Abort(); } catch (Exception) { }
        }
    }

    private void Serve(HttpListenerContext context)
    {
        // Basic credentials are accepted only over TLS and validated by Windows.
        if (!context.Request.IsSecureConnection)
        {
            // Never challenge for credentials over HTTP or trust the Host header.
            if (context.Request.RawUrl == "/" &&
                (context.Request.HttpMethod == "GET" || context.Request.HttpMethod == "HEAD"))
                context.Response.Redirect(new UriBuilder("https", context.Request.LocalEndPoint.Address.ToString(), httpsPort).Uri.AbsoluteUri);
            else
                context.Response.StatusCode = 403;
            return;
        }
        WindowsIdentity identity;
        try
        {
            string header = context.Request.Headers["Authorization"];
            if (header == null || !header.StartsWith("Basic ", StringComparison.OrdinalIgnoreCase))
                throw new UnauthorizedAccessException();
            string credentials;
            try
            {
                credentials = new UTF8Encoding(false, true).GetString(Convert.FromBase64String(header.Substring(6)));
            }
            catch (FormatException) { throw new UnauthorizedAccessException(); }
            catch (DecoderFallbackException) { throw new UnauthorizedAccessException(); }
            int separator = credentials.IndexOf(':');
            if (separator <= 0) throw new UnauthorizedAccessException();
            identity = WindowsSignIn.Authenticate(credentials.Substring(0, separator), credentials.Substring(separator + 1));
            requestAccount = credentials.Substring(0, separator);
            requestPassword = credentials.Substring(separator + 1);
        }
        catch (UnauthorizedAccessException)
        {
            context.Response.StatusCode = 401;
            context.Response.AddHeader("WWW-Authenticate", "Basic realm=\"SMB Share Manager\", charset=\"UTF-8\"");
            return;
        }
        try
        {
            using (identity)
            using (identity.Impersonate())
                ServeAuthenticated(context);
        }
        finally
        {
            requestAccount = null;
            requestPassword = null;
        }
    }

    private static string ShareUrl(BrowserGrant grant)
    {
        return "/" + Uri.EscapeDataString(grant.Name) + "/";
    }

    private void ShowShares(HttpListenerContext context)
    {
        if (context.Request.QueryString["list"] != "1") { Asset(context, "WebApp.html"); return; }
        List<BrowserGrant> snapshot;
        lock (sync) snapshot = new List<BrowserGrant>(grants.Values);
        snapshot.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name));
        var entries = new List<object>();
        foreach (var grant in snapshot)
        {
            LibraryIndex index = null;
            string path;
            try
            {
                if (!SharePermissions.Allows(grant, false)) continue;
                path = Resolve(grant.Root, new string[0]);
                using (var locks = new DirectoryLocks(path, true))
                {
                    if (context.Request.Headers["X-Library"] != null)
                        index = IndexFor(grant, context.Request.Headers["X-Library-Type"] == "audio");
                }
            }
            catch (UnauthorizedAccessException) { continue; }
            catch (IOException) { continue; }
            object scan = index == null ? null : index.Summary(path);
            if (index != null && !index.Complete && (context.Request.QueryString["summary"] == "1" ||
                context.Request.Headers["X-Library-Feed"] == "1"))
                QueueAccount(grant, context.Request.Headers["X-Library-Type"] == "audio", index);
            entries.Add(new { name = grant.Name, url = ShareUrl(grant), directory = true,
                size = (long?)null, modified = (string)null,
                revision = index == null ? null : index.Id + "-" + index.Revision,
                scanning = index != null && index.Scanning, feed = scan != null, scan = scan });
        }
        Json(context, 200, new { name = "Shared folders", path = "/", parent = (string)null,
            share = (string)null, canWrite = false, csrf = csrf, entries = entries,
            user = WindowsIdentity.GetCurrent().Name, truncated = false });
    }

    // Serve file metadata from the signed-in account's index. The client
    // supplies only a folder offset, never a filesystem path or a cache scope.
    private static object MediaPage(LibraryIndex index, string root, bool videosOnly, int offset)
    {
        var paths = index.FeedPaths(videosOnly);
        var results = new List<object>();
        int files = 0, checkedFolders = 0, skipped = 0;
        string prefix = root.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        while (offset < paths.Length && checkedFolders < 64 && files < 512)
        {
            checkedFolders++;
            string path = paths[offset++];
            if (!String.Equals(path, root, StringComparison.OrdinalIgnoreCase) &&
                !path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) { skipped++; continue; }
            try
            {
                using (var held = new DirectoryLocks(path, true, root))
                {
                    FolderSnapshot snapshot = index.Peek(path, LibraryIndex.Stamp(path));
                    if (snapshot == null) { skipped++; continue; }
                    var entries = new List<object>();
                    foreach (var entry in snapshot.Entries)
                    {
                        if (entry.directory || (videosOnly && !LibraryVideo.IsMatch(Path.GetExtension(entry.name)))) continue;
                        entries.Add(new { entry.name, entry.size, entry.modified });
                    }
                    files += entries.Count;
                    string[] parts = path.Length <= prefix.Length ? new string[0] :
                        path.Substring(prefix.Length).Split(Path.DirectorySeparatorChar);
                    results.Add(new { parts = parts, entries = entries });
                }
            }
            catch (Exception e) { if (!ScanError(e)) throw; skipped++; }
        }
        return new { folders = results, next = offset < paths.Length ? (int?)offset : null, skipped = skipped };
    }

    // A machine catalog is only a source of candidate names. Callers hold
    // DirectoryLocks under their own identity. Re-read attributes and metadata
    // for every candidate before putting anything in the account's index.
    private static FolderSnapshot ReadListing(string path, string url, bool media, bool audioOnly,
        LibraryIndex catalog, string stamp)
    {
        IEnumerable<string> children = null;
        if (catalog != null)
        {
            var snapshot = catalog.Peek(path, stamp);
            if (snapshot != null && !snapshot.Truncated && !snapshot.Incomplete)
                children = snapshot.Entries.ConvertAll(item => Path.Combine(path, item.name));
        }
        if (children == null) children = Directory.EnumerateFileSystemEntries(path);
        var entries = new List<LibraryEntry>();
        int displayed = 0;
        bool truncated = false;
        bool incomplete = false;
        foreach (string child in children)
        {
            if (!audioOnly && ++displayed > 5000) { truncated = true; break; }
            FileAttributes attributes;
            try { attributes = File.GetAttributes(child); }
            catch (UnauthorizedAccessException) { incomplete = true; continue; }
            catch (FileNotFoundException) { continue; }
            catch (DirectoryNotFoundException) { continue; }
            if ((attributes & FileAttributes.ReparsePoint) != 0) continue;
            string name = Path.GetFileName(child);
            if (name.StartsWith(".smb-upload-", StringComparison.OrdinalIgnoreCase)) continue;
            bool directory = (attributes & FileAttributes.Directory) != 0;
            if (media && !directory && !(audioOnly ? LibraryAudio : LibraryMedia).IsMatch(Path.GetExtension(name))) continue;
            if (audioOnly && ++displayed > 5000) { truncated = true; break; }
            try
            {
                var info = new FileInfo(child);
                entries.Add(new LibraryEntry { name = name, url = url + Uri.EscapeDataString(name) + (directory ? "/" : ""),
                    directory = directory, size = directory ? (long?)null : info.Length,
                    modified = File.GetLastWriteTimeUtc(child).ToString("o") });
            }
            catch (IOException) { incomplete = true; }
            catch (UnauthorizedAccessException) { incomplete = true; }
        }
        return new FolderSnapshot { Entries = entries, Truncated = truncated, Incomplete = incomplete };
    }

    private void ServeAuthenticated(HttpListenerContext context)
    {
        var response = context.Response;
        response.Headers["Cache-Control"] = "no-store";
        response.Headers["Referrer-Policy"] = "no-referrer";
        response.Headers["X-Content-Type-Options"] = "nosniff";
        response.Headers["X-Frame-Options"] = "DENY";
        response.Headers["Content-Security-Policy"] = "default-src 'none'; script-src 'self'; worker-src 'self'; style-src 'self'; font-src blob:; connect-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; base-uri 'none'; frame-ancestors 'none'; form-action 'none'";
        try
        {
            string method = context.Request.HttpMethod;
            if (method != "GET" && method != "HEAD" && method != "POST")
            {
                response.Headers["Allow"] = "GET, HEAD, POST";
                Reply(context, 405, "Unsupported method", "Use the file manager controls.");
                return;
            }
            string raw = context.Request.RawUrl.Split('?')[0];
            if (raw == "/")
            {
                if (method == "POST") { Reply(context, 405, "Choose a folder", "Changes require a shared folder."); return; }
                string asset = context.Request.QueryString["asset"];
                if (asset == "Launcher.js" || asset == "WebApp.css" || asset == "WebApp.js" || asset == "OfficePreview.mjs" || asset == "PdfRenderer.mjs" || asset == "PdfWorker.mjs") { Asset(context, asset); return; }
                if (context.Request.QueryString["list"] == "1") ShowShares(context);
                else Asset(context, "Launcher.html");
                return;
            }
            string[] route = raw.Split('/');
            BrowserGrant grant = null;
            if (route.Length >= 2)
                lock (sync) grants.TryGetValue(Uri.UnescapeDataString(route[1]), out grant);
            // Published share URLs end in '/'. Preserve those even for shares named after apps.
            if (route.Length == 2 || (grant == null && route.Length == 3 && route[2] == ""))
            {
                string app = route[1].ToLowerInvariant();
                if (app == "mydrive" || app == "myphotos" || app == "mytube" || app == "mymusic")
                {
                    if (method == "POST") Reply(context, 405, "Choose a folder", "Changes require a shared folder.");
                    else if (app == "mydrive") ShowShares(context);
                    else if (route.Length == 3) response.Redirect(app == "myphotos" ? "/MyPhotos" : app == "mymusic" ? "/MyMusic" : "/MyTube");
                    else Asset(context, "WebApp.html");
                    return;
                }
            }
            if (grant == null)
            {
                Reply(context, 404, "Link not found", "Ask the PC owner for a browser access link.");
                return;
            }
            if (!SharePermissions.Allows(grant, false)) throw new UnauthorizedAccessException();
            var parts = new List<string>();
            for (int i = 2; i < route.Length; i++)
                if (route[i].Length > 0) parts.Add(Uri.UnescapeDataString(route[i]));
            string path = Resolve(grant.Root, parts.ToArray());
            bool isDirectory = Directory.Exists(path);
            if (method == "POST")
            {
                if (!isDirectory) throw new UnauthorizedAccessException();
                Mutate(context, grant, path);
                return;
            }
            using (var locks = new DirectoryLocks(isDirectory ? path : Path.GetDirectoryName(path),
                isDirectory && context.Request.QueryString["list"] == "1"))
            {
            if (isDirectory)
            {
                if (context.Request.QueryString["zip"] == "1")
                {
                    DownloadFolder(context, path, parts.Count == 0 ? grant.Name : parts[parts.Count - 1]);
                    return;
                }
                if (context.Request.QueryString["list"] != "1") { Asset(context, "WebApp.html"); return; }
                string url = ShareUrl(grant);
                foreach (string part in parts) url += Uri.EscapeDataString(part) + "/";
                string parent = parts.Count == 0 ? "/" : ShareUrl(grant);
                for (int i = 0; i < parts.Count - 1; i++) parent += Uri.EscapeDataString(parts[i]) + "/";
                string library = context.Request.Headers["X-Library"];
                bool summary = context.Request.QueryString["summary"] == "1";
                bool audioOnly = library != null && context.Request.Headers["X-Library-Type"] == "audio";
                LibraryIndex index = library == null ? null : IndexFor(grant, audioOnly);
                string feed = context.Request.QueryString["feed"];
                if (feed != null)
                {
                    int offset;
                    if (index == null || parts.Count != 0 || library != "read" ||
                        (feed != "videos" && feed != "media") ||
                        !Int32.TryParse(context.Request.QueryString["offset"], out offset) || offset < 0)
                    { response.StatusCode = 400; return; }
                    Json(context, 200, MediaPage(index, path, feed == "videos", offset));
                    return;
                }
                long before = index == null ? 0 : index.Revision;
                string stamp = index == null ? null : LibraryIndex.Stamp(path);
                if (index != null && library != "refresh")
                {
                    FolderSnapshot cached = index.Get(path, url, stamp);
                    if (cached != null)
                    {
                        if (library == cached.Version) { response.StatusCode = 204; return; }
                        var children = library == "read" ? CachedChildren(index, path, cached, summary) : null;
                        Json(context, 200, LibraryListing(url, cached, true, summary, children));
                        return;
                    }
                }
                FolderSnapshot result = ReadListing(path, url, library != null, audioOnly,
                    library == "refresh" || index == null ? null : index.Catalog, stamp);
                if (library != null)
                {
                    if (index != null) index.Put(path, before, stamp, result);
                    Json(context, 200, LibraryListing(url, result, false, summary, null));
                    return;
                }
                Json(context, 200, new { name = parts.Count == 0 ? grant.Name : parts[parts.Count - 1],
                    path = url, parent = parent, share = grant.Name, canWrite = SharePermissions.Allows(grant, true),
                    csrf = csrf, entries = result.Entries, user = WindowsIdentity.GetCurrent().Name, truncated = result.Truncated });
            }
            else if (context.Request.QueryString["media"] != null)
            {
                ServeMedia(context, path);
            }
            else
            {
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    VerifyOpenedPath(file.SafeFileHandle, path);
                    if (context.Request.QueryString["preview"] == "1")
                    {
                        string extension = Path.GetExtension(path).ToLowerInvariant();
                        bool image = extension == ".jpg" || extension == ".jpeg" || extension == ".png" ||
                            extension == ".gif" || extension == ".webp" || extension == ".bmp" || extension == ".ico";
                        bool office = extension == ".docx" || extension == ".xlsx" || extension == ".pptx";
                        if (!image && !office && extension != ".pdf" && extension != ".txt")
                        { Reply(context, 415, "Preview unavailable", "Download this file to open it."); return; }
                        long limit = (extension == ".txt" ? 2L : office ? 25L : 100L) * 1024 * 1024;
                        if (file.Length > limit)
                        { Reply(context, 413, "Preview too large", "Download this file to open it."); return; }
                    }
                    response.ContentType = "application/octet-stream";
                    response.Headers["Content-Disposition"] = "attachment; filename=\"download\"; filename*=UTF-8''" + Uri.EscapeDataString(Path.GetFileName(path));
                    response.ContentLength64 = file.Length;
                    if (context.Request.HttpMethod == "GET") file.CopyTo(response.OutputStream);
                }
            }
            }
        }
        catch (FileNotFoundException) { Reply(context, 404, "Not found", "This file is no longer available."); }
        catch (DirectoryNotFoundException) { Reply(context, 404, "Not found", "This folder is no longer available."); }
        catch (UnauthorizedAccessException) { Reply(context, 403, "Unavailable", "This path cannot be accessed through the browser."); }
        catch (ArgumentException) { Reply(context, 400, "Invalid path", "Use the original browser link."); }
        catch (IOException) { Reply(context, 409, "Unable to change this item", "The name may already exist, the item is busy, or the folder is not empty."); }
    }

    // .NET Framework's ZIP writer reads Position even on a non-seekable output.
    private sealed class ZipResponseStream : Stream
    {
        private readonly Stream output;
        private long written;
        public ZipResponseStream(Stream output) { this.output = output; }
        public override bool CanRead { get { return false; } }
        public override bool CanSeek { get { return false; } }
        public override bool CanWrite { get { return true; } }
        public override long Length { get { return written; } }
        public override long Position
        {
            get { return written; }
            set { throw new NotSupportedException(); }
        }
        public override void Write(byte[] buffer, int offset, int count)
        {
            output.Write(buffer, offset, count);
            written += count;
        }
        public override void Flush() { output.Flush(); }
        public override int Read(byte[] buffer, int offset, int count) { throw new NotSupportedException(); }
        public override long Seek(long offset, SeekOrigin origin) { throw new NotSupportedException(); }
        public override void SetLength(long value) { throw new NotSupportedException(); }
    }

    private static void DownloadFolder(HttpListenerContext context, string path, string name)
    {
        var response = context.Response;
        response.ContentType = "application/zip";
        response.Headers["Content-Disposition"] = "attachment; filename=\"folder.zip\"; filename*=UTF-8''" +
            Uri.EscapeDataString(name + ".zip");
        if (context.Request.HttpMethod == "HEAD") return;
        response.SendChunked = true;
        try
        {
            var output = new ZipResponseStream(new BufferedStream(response.OutputStream, 65536));
            using (var zip = new ZipArchive(output, ZipArchiveMode.Create, true, Encoding.UTF8))
            {
                WriteFolder(zip, path, "");
            }
            output.Flush();
        }
        catch (Exception error)
        {
            // Never finish a partial download or append an HTML error to a ZIP stream.
            // HandleRequest aborts the connection for errors outside the normal HTTP handlers.
            throw new InvalidOperationException("Folder download interrupted.", error);
        }
    }

    // The caller holds DirectoryLocks for this directory for the entire enumeration.
    private static void WriteFolder(ZipArchive zip, string directory, string prefix)
    {
        foreach (string path in Directory.EnumerateFileSystemEntries(directory))
        {
            string name = Path.GetFileName(path);
            if (name.StartsWith(".smb-upload-", StringComparison.OrdinalIgnoreCase)) continue;
            ValidateName(name);
            FileAttributes attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReparsePoint) != 0) continue;
            string relative = prefix + name;
            if ((attributes & FileAttributes.Directory) != 0)
            {
                using (var locks = new DirectoryLocks(path))
                {
                    zip.CreateEntry(relative + "/");
                    WriteFolder(zip, path, relative + "/");
                }
            }
            else
            {
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    VerifyOpenedPath(file.SafeFileHandle, path);
                    var entry = zip.CreateEntry(relative, CompressionLevel.Fastest);
                    DateTime modified = File.GetLastWriteTime(path);
                    if (modified.Year >= 1980 && modified.Year <= 2107) entry.LastWriteTime = modified;
                    using (var output = entry.Open()) file.CopyTo(output);
                }
            }
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "CreateDirectoryW")]
    private static extern bool MakeDirectory(string path, IntPtr security);

    private void Mutate(HttpListenerContext context, BrowserGrant grant, string directory)
    {
        string origin = context.Request.Headers["Origin"];
        if (context.Request.Headers["X-SMB-CSRF"] != csrf ||
            !String.Equals(origin, context.Request.Url.GetLeftPart(UriPartial.Authority), StringComparison.OrdinalIgnoreCase))
            throw new UnauthorizedAccessException();
        if (!SharePermissions.Allows(grant, true)) throw new UnauthorizedAccessException();
        string name = context.Request.QueryString["name"];
        ValidateName(name);
        string destination = Path.Combine(directory, name);
        using (var locks = new DirectoryLocks(directory))
        {
            switch (context.Request.QueryString["action"])
            {
                case "mkdir":
                    if (!MakeDirectory(destination, IntPtr.Zero)) ThrowFileError();
                    break;
                case "rename":
                    string newName = context.Request.QueryString["to"];
                    ValidateName(newName);
                    using (var file = OpenForChange(Resolve(directory, new[] { name })))
                        RenameHandle(file, Path.Combine(directory, newName));
                    break;
                case "delete":
                    using (var file = OpenForChange(Resolve(directory, new[] { name }))) DeleteHandle(file);
                    break;
                case "upload":
                    long length = context.Request.ContentLength64;
                    if (length < 0 || length > MaxUpload)
                    {
                        Reply(context, 413, "Upload too large", "Choose a file up to 1 GB.");
                        return;
                    }
                    string temporary = Path.Combine(directory, ".smb-upload-" + Guid.NewGuid().ToString("N"));
                    using (var handle = CreateFile(temporary, 0x40010000, 0, IntPtr.Zero, 1, 0x80, IntPtr.Zero))
                    {
                        if (handle.IsInvalid) ThrowFileError();
                        bool completed = false;
                        try
                        {
                            VerifyOpenedPath(handle, temporary);
                            // The handle has DELETE access for atomic no-overwrite rename.
                            using (var output = new FileStream(handle, FileAccess.Write))
                            {
                                try
                                {
                                    byte[] buffer = new byte[65536];
                                    long remaining = length;
                                    while (remaining > 0)
                                    {
                                        int read = context.Request.InputStream.Read(buffer, 0, (int)Math.Min(buffer.Length, remaining));
                                        if (read == 0) throw new IOException("Upload interrupted.");
                                        output.Write(buffer, 0, read);
                                        remaining -= read;
                                    }
                                    output.Flush(true);
                                    if (!SharePermissions.Allows(grant, true)) throw new UnauthorizedAccessException();
                                    RenameHandle(handle, destination);
                                    completed = true;
                                }
                                finally { if (!completed) DeleteHandle(handle); }
                            }
                        }
                        finally
                        {
                            if (!completed && !handle.IsClosed) DeleteHandle(handle);
                        }
                    }
                    break;
                default:
                    Reply(context, 400, "Unknown action", "Use upload, new folder, rename, or delete.");
                    return;
            }
        }
        Json(context, 200, new { ok = true });
    }

    private static readonly Dictionary<string, string> VideoTypes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
    {
        { ".mp4", "video/mp4" }, { ".m4v", "video/mp4" }, { ".webm", "video/webm" },
        { ".ogv", "video/ogg" }, { ".ogg", "audio/ogg" }, { ".mov", "video/quicktime" },
        { ".mp3", "audio/mpeg" }, { ".wav", "audio/wav" }, { ".wave", "audio/wav" },
        { ".m4a", "audio/mp4" }, { ".m4b", "audio/mp4" }, { ".aac", "audio/aac" }, { ".flac", "audio/flac" },
        { ".opus", "audio/ogg" }, { ".oga", "audio/ogg" }, { ".weba", "audio/webm" }
    };

    private const string VideoExtensions = "mp4|m4v|webm|ogv|mov|mkv|avi|wmv|flv|mpg|mpeg|mts|m2ts|ts|3gp|3g2|vob|asf|divx|f4v|mxf|rm|rmvb|ogm|dv";
    private static readonly Regex LibraryVideo = new Regex(@"^\.(" + VideoExtensions + ")$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex LibraryMedia = new Regex(@"^\.(jpg|jpeg|png|gif|webp|bmp|ico|" + VideoExtensions + ")$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly Regex LibraryAudio = new Regex(@"^\.(mp3|wav|wave|m4a|aac|flac|ogg|oga|opus|weba|wma|aiff|aif|amr|ac3|dts|ape|mka|m4b|au|caf|wv)$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    private void ServeMedia(HttpListenerContext context, string path)
    {
        string mode = context.Request.QueryString["media"];
        if (mode == "thumbnail")
        {
            if (!LibraryVideo.IsMatch(Path.GetExtension(path)))
            { context.Response.StatusCode = 415; return; }
            using (var source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                VerifyOpenedPath(source.SafeFileHandle, path);
                string sid = WindowsIdentity.GetCurrent().User.Value;
                string cached = MediaTools.CachedThumbnail(path, sid);
                if (cached == null)
                {
                    if (MediaTools.OutputFor(path, sid) != null)
                        context.Response.Headers["X-Thumbnail-Source"] = "converted";
                    context.Response.StatusCode = 415;
                    return;
                }
                using (var file = new FileStream(cached, FileMode.Open, FileAccess.Read, FileShare.Read))
                using (var reader = new BinaryReader(file))
                {
                    VerifyOpenedPath(file.SafeFileHandle, cached);
                    if (file.Length < 8 || file.Length > 1024 * 1024) { context.Response.StatusCode = 415; return; }
                    byte[] jpg = reader.ReadBytes((int)file.Length - 4);
                    context.Response.Headers["X-Duration"] = reader.ReadInt32().ToString();
                    Send(context, 200, "image/jpeg", jpg);
                }
            }
            return;
        }
        if (mode == "status")
        {
            string tool = MediaTools.FFmpegPath();
            if (tool == null)
            {
                Json(context, 200, new { state = "error", percent = 0,
                    message = "Media conversion is not available on this PC. Download this file to play it locally." });
                return;
            }
            // Confirm this account can read the file before FFmpeg is launched.
            using (var probe = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                VerifyOpenedPath(probe.SafeFileHandle, path);
            MediaJob job;
            try
            {
                string account = requestAccount;
                string password = requestPassword;
                if (account == null || password == null) throw new UnauthorizedAccessException();
                job = MediaTools.Start(path, WindowsIdentity.GetCurrent().User.Value, tool,
                    delegate { return WindowsSignIn.AuthenticateInteractive(account, password); });
            }
            catch (UnauthorizedAccessException)
            {
                Json(context, 200, new { state = "error", percent = 0,
                    message = "Media conversion is not available for this account. Download this file to play it locally." });
                return;
            }
            Json(context, 200, new { state = job.State, percent = job.Percent, message = job.Message });
            return;
        }
        if (mode == "converted")
        {
            // Cached content must obey the source file's current NTFS permissions.
            using (var probe = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                VerifyOpenedPath(probe.SafeFileHandle, path);
            string output = MediaTools.OutputFor(path, WindowsIdentity.GetCurrent().User.Value);
            if (output == null)
            {
                Reply(context, 409, "Media not ready", "Wait for the file to finish preparing.");
                return;
            }
            string prepared;
            if (!VideoTypes.TryGetValue(Path.GetExtension(output), out prepared)) prepared = "application/octet-stream";
            SendMedia(context, output, prepared);
            return;
        }
        string original;
        if (!VideoTypes.TryGetValue(Path.GetExtension(path), out original)) original = "application/octet-stream";
        SendMedia(context, path, original);
    }

    // Serve a file with byte-range support so video seeking works.
    private static void SendMedia(HttpListenerContext context, string path, string type)
    {
        using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        {
            VerifyOpenedPath(file.SafeFileHandle, path);
            long length = file.Length;
            var response = context.Response;
            response.Headers["Accept-Ranges"] = "bytes";
            response.ContentType = type;
            response.Headers["Content-Disposition"] = "inline; filename=\"video\"; filename*=UTF-8''" +
                Uri.EscapeDataString(Path.GetFileName(path));
            long start = 0, end = length - 1;
            bool partial = false;
            string range = context.Request.Headers["Range"];
            if (!String.IsNullOrEmpty(range) && range.StartsWith("bytes=", StringComparison.OrdinalIgnoreCase))
            {
                string spec = range.Substring(6).Split(',')[0].Trim();
                int dash = spec.IndexOf('-');
                if (dash < 0) { RangeError(context, length); return; }
                string first = spec.Substring(0, dash).Trim();
                string last = spec.Substring(dash + 1).Trim();
                if (first.Length == 0)
                {
                    long suffix;
                    if (!Int64.TryParse(last, out suffix) || suffix <= 0) { RangeError(context, length); return; }
                    start = Math.Max(0, length - suffix);
                }
                else
                {
                    if (!Int64.TryParse(first, out start) || start < 0 || start >= length) { RangeError(context, length); return; }
                    if (last.Length > 0)
                    {
                        if (!Int64.TryParse(last, out end)) { RangeError(context, length); return; }
                        if (end > length - 1) end = length - 1;
                    }
                }
                if (end < start) { RangeError(context, length); return; }
                partial = true;
            }
            long count = end - start + 1;
            if (partial)
            {
                response.StatusCode = 206;
                response.Headers["Content-Range"] = "bytes " + start + "-" + end + "/" + length;
            }
            else response.StatusCode = 200;
            response.ContentLength64 = count;
            if (context.Request.HttpMethod == "HEAD") return;
            file.Seek(start, SeekOrigin.Begin);
            var buffer = new byte[65536];
            long remaining = count;
            while (remaining > 0)
            {
                int read = file.Read(buffer, 0, (int)Math.Min(buffer.Length, remaining));
                if (read <= 0) break;
                response.OutputStream.Write(buffer, 0, read);
                remaining -= read;
            }
        }
    }

    private static void RangeError(HttpListenerContext context, long length)
    {
        context.Response.StatusCode = 416;
        context.Response.Headers["Content-Range"] = "bytes */" + length;
        context.Response.ContentLength64 = 0;
    }

    private static void Reply(HttpListenerContext context, int code, string title, string message)
    {
        Json(context, code, new { error = title + ". " + message });
    }

    private static void Json(HttpListenerContext context, int code, object value)
    {
        var serializer = new JavaScriptSerializer { MaxJsonLength = 8 * 1024 * 1024 };
        Send(context, code, "application/json; charset=utf-8", Encoding.UTF8.GetBytes(serializer.Serialize(value)));
    }

    private void Asset(HttpListenerContext context, string name)
    {
        byte[] data;
        if (!assets.TryGetValue(name, out data)) throw new FileNotFoundException();
        string type = name.EndsWith(".js") || name.EndsWith(".mjs") ? "text/javascript" : name.EndsWith(".css") ? "text/css" : "text/html";
        Send(context, 200, type + "; charset=utf-8", data);
    }

    private static void Send(HttpListenerContext context, int code, string type, byte[] data)
    {
        context.Response.StatusCode = code;
        context.Response.ContentType = type;
        context.Response.ContentLength64 = data.Length;
        if (context.Request.HttpMethod != "HEAD") context.Response.OutputStream.Write(data, 0, data.Length);
    }

    public void Dispose()
    {
        stopping = true;
        lock (sync) Monitor.PulseAll(sync);
        if (scanner != null) scanner.Join(3000);
        MediaTools.Stop();
        listener.Close();
        lock (sync)
        {
            ClearIndexes();
            if (mediaIndex != null) mediaIndex.Dispose();
        }
    }
}
