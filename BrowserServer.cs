using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Text;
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

public static class WindowsSignIn
{
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LogonUser(string name, string domain, string password,
        int logonType, int provider, out IntPtr token);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    public static WindowsIdentity Authenticate(string account, string password)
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
        if (!LogonUser(name, domain, password, 3, 0, out token))
            throw new UnauthorizedAccessException("Windows could not sign in with that account and password.");
        try { return new WindowsIdentity(token); }
        finally { CloseHandle(token); }
    }
}

public sealed class WebFolderServer : IDisposable
{
    private readonly HttpListener listener = new HttpListener();
    private readonly object sync = new object();
    private Dictionary<string, BrowserGrant> grants = new Dictionary<string, BrowserGrant>(StringComparer.OrdinalIgnoreCase);
    private int active;
    private int httpsPort;
    private string redirectPrefix;
    private readonly Dictionary<string, byte[]> assets = new Dictionary<string, byte[]>();
    private readonly string csrf;
    private const long MaxUpload = 1024L * 1024 * 1024;

    private static readonly Dictionary<string, string> MimeTypes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
    {
        { ".jpg", "image/jpeg" },
        { ".jpeg", "image/jpeg" },
        { ".png", "image/png" },
        { ".gif", "image/gif" },
        { ".webp", "image/webp" },
        { ".svg", "image/svg+xml" },
        { ".bmp", "image/bmp" },
        { ".ico", "image/x-icon" },
        { ".pdf", "application/pdf" },
        { ".txt", "text/plain" },
        { ".html", "text/html" },
        { ".htm", "text/html" },
        { ".css", "text/css" },
        { ".js", "application/javascript" },
        { ".json", "application/json" },
        { ".xml", "application/xml" },
        { ".zip", "application/zip" },
    };

    private static string MimeFor(string extension)
    {
        string mime;
        return MimeTypes.TryGetValue(extension, out mime) ? mime : null;
    }

    private static string FileNameHeader(string name, bool inline_)
    {
        var ascii = new StringBuilder();
        foreach (char c in name)
        {
            if (c < 128) ascii.Append(c);
            else ascii.Append('_');
        }
        var encoded = Uri.EscapeDataString(name);
        var disposition = inline_ ? "inline" : "attachment";
        return disposition + "; filename=\"" + ascii + "\"; filename*=UTF-8''" + encoded;
    }

    public WebFolderServer()
    {
        byte[] bytes = new byte[32];
        using (var random = RandomNumberGenerator.Create()) random.GetBytes(bytes);
        csrf = Convert.ToBase64String(bytes);
    }

    public void LoadAssets(string directory)
    {
        foreach (string name in new[] { "WebApp.html", "WebApp.css", "WebApp.js" })
            assets[name] = File.ReadAllBytes(Path.Combine(directory, name));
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
        lock (sync) grants = next;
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
                context.Response.StatusCode = 503;
                context.Response.Close();
                continue;
            }
            ThreadPool.QueueUserWorkItem(delegate {
                try { Serve(context); }
                catch (Exception) {
                    try { context.Response.Abort(); } catch (ObjectDisposedException) { }
                }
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
        public DirectoryLocks(string path)
        {
            var chain = new List<string>();
            for (string current = Path.GetFullPath(path); current != null; current = Path.GetDirectoryName(current))
                chain.Insert(0, current);
            try
            {
                foreach (string directory in chain)
                {
                    // Disallow renames while enumerating: no FILE_SHARE_DELETE.
                    var handle = CreateFile(directory, 0x80, 3, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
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
            context.Response.Close();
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
        }
        catch (UnauthorizedAccessException)
        {
            context.Response.StatusCode = 401;
            context.Response.AddHeader("WWW-Authenticate", "Basic realm=\"SMB Share Manager\", charset=\"UTF-8\"");
            context.Response.Close();
            return;
        }
        using (identity)
        using (identity.Impersonate())
            ServeAuthenticated(context);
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
            try
            {
                if (!SharePermissions.Allows(grant, false)) continue;
                string path = Resolve(grant.Root, new string[0]);
                using (var locks = new DirectoryLocks(path))
                using (var probe = Directory.EnumerateFileSystemEntries(path).GetEnumerator())
                    probe.MoveNext();
            }
            catch (UnauthorizedAccessException) { continue; }
            catch (IOException) { continue; }
            entries.Add(new { name = grant.Name, url = ShareUrl(grant), directory = true,
                size = (long?)null, modified = (string)null });
        }
        Json(context, 200, new { name = "Shared folders", path = "/", parent = (string)null,
            share = (string)null, canWrite = false, csrf = csrf, entries = entries,
            user = WindowsIdentity.GetCurrent().Name, truncated = false });
    }

    private void ServeAuthenticated(HttpListenerContext context)
    {
        var response = context.Response;
        response.Headers["Cache-Control"] = "no-store";
        response.Headers["Referrer-Policy"] = "no-referrer";
        response.Headers["X-Content-Type-Options"] = "nosniff";
        response.Headers["X-Frame-Options"] = "DENY";
        response.Headers["Content-Security-Policy"] = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; frame-ancestors 'none'; form-action 'none'";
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
                if (asset == "WebApp.css" || asset == "WebApp.js") { Asset(context, asset); return; }
                ShowShares(context);
                return;
            }
            string[] route = raw.Split('/');
            BrowserGrant grant = null;
            if (route.Length >= 2)
                lock (sync) grants.TryGetValue(Uri.UnescapeDataString(route[1]), out grant);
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
            using (var locks = new DirectoryLocks(isDirectory ? path : Path.GetDirectoryName(path)))
            {
            if (isDirectory)
            {
                if (context.Request.QueryString["list"] != "1") { Asset(context, "WebApp.html"); return; }
                string url = ShareUrl(grant);
                foreach (string part in parts) url += Uri.EscapeDataString(part) + "/";
                string parent = parts.Count == 0 ? "/" : ShareUrl(grant);
                for (int i = 0; i < parts.Count - 1; i++) parent += Uri.EscapeDataString(parts[i]) + "/";
                var entries = new List<object>();
                int displayed = 0;
                bool truncated = false;
                foreach (string child in Directory.EnumerateFileSystemEntries(path))
                {
                    if (++displayed > 5000) { truncated = true; break; }
                    FileAttributes attributes;
                    try { attributes = File.GetAttributes(child); }
                    catch (UnauthorizedAccessException) { continue; }
                    catch (FileNotFoundException) { continue; }
                    catch (DirectoryNotFoundException) { continue; }
                    if ((attributes & FileAttributes.ReparsePoint) != 0) continue;
                    string name = Path.GetFileName(child);
                    if (name.StartsWith(".smb-upload-", StringComparison.OrdinalIgnoreCase)) continue;
                    bool directory = (attributes & FileAttributes.Directory) != 0;
                    try
                    {
                        var info = new FileInfo(child);
                        entries.Add(new { name = name, url = url + Uri.EscapeDataString(name) + (directory ? "/" : ""),
                            directory = directory, size = directory ? (long?)null : info.Length,
                            modified = File.GetLastWriteTimeUtc(child).ToString("o") });
                    }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                Json(context, 200, new { name = parts.Count == 0 ? grant.Name : parts[parts.Count - 1],
                    path = url, parent = parent, share = grant.Name, canWrite = SharePermissions.Allows(grant, true),
                    csrf = csrf, entries = entries, user = WindowsIdentity.GetCurrent().Name, truncated = truncated });
            }
            else
            {
                bool preview = context.Request.QueryString["preview"] == "1";
                string extension = Path.GetExtension(path);
                string mime = MimeFor(extension);
                bool inlineable = !String.IsNullOrEmpty(mime) && (mime.StartsWith("image/", StringComparison.OrdinalIgnoreCase) || mime == "application/pdf");
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    VerifyOpenedPath(file.SafeFileHandle, path);
                    response.ContentType = mime ?? "application/octet-stream";
                    response.Headers["Content-Disposition"] = FileNameHeader(Path.GetFileName(path), preview && inlineable);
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
        finally { response.Close(); }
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
        string type = name.EndsWith(".js") ? "text/javascript" : name.EndsWith(".css") ? "text/css" : "text/html";
        Send(context, 200, type + "; charset=utf-8", data);
    }

    private static void Send(HttpListenerContext context, int code, string type, byte[] data)
    {
        context.Response.StatusCode = code;
        context.Response.ContentType = type;
        context.Response.ContentLength64 = data.Length;
        if (context.Request.HttpMethod != "HEAD") context.Response.OutputStream.Write(data, 0, data.Length);
    }

    public void Dispose() { listener.Close(); }
}
