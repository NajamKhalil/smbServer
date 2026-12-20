using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public sealed class BrowserGrant
{
    public string Name;
    public string Root;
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
            if (part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ") ||
                part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || part.IndexOf('/') >= 0 ||
                part.IndexOf('\\') >= 0 || part.IndexOf(':') >= 0)
                throw new UnauthorizedAccessException();
            candidate = Path.Combine(candidate, part);
            CheckEntry(candidate);
        }
        return candidate;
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
        List<BrowserGrant> snapshot;
        lock (sync) snapshot = new List<BrowserGrant>(grants.Values);
        snapshot.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name));
        var html = new StringBuilder("<h1>Shared folders</h1><ul>");
        int visible = 0;
        foreach (var grant in snapshot)
        {
            // Probe list permission under the signed-in user's Windows identity.
            try
            {
                string path = Resolve(grant.Root, new string[0]);
                using (var locks = new DirectoryLocks(path))
                using (var entries = Directory.EnumerateFileSystemEntries(path).GetEnumerator())
                    entries.MoveNext();
            }
            catch (UnauthorizedAccessException) { continue; }
            catch (IOException) { continue; }
            html.Append("<li><a href='").Append(Html(ShareUrl(grant))).Append("'>")
                .Append(Html(grant.Name)).Append("</a></li>");
            visible++;
        }
        html.Append("</ul>");
        if (visible == 0) html.Append("<p>No shared folders are available to this account.</p>");
        Page(context, 200, html.ToString());
    }

    private void ServeAuthenticated(HttpListenerContext context)
    {
        var response = context.Response;
        response.Headers["Cache-Control"] = "no-store";
        response.Headers["Referrer-Policy"] = "no-referrer";
        response.Headers["X-Content-Type-Options"] = "nosniff";
        response.Headers["X-Frame-Options"] = "DENY";
        response.Headers["Content-Security-Policy"] = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'";
        try
        {
            if (context.Request.HttpMethod != "GET" && context.Request.HttpMethod != "HEAD")
            {
                response.Headers["Allow"] = "GET, HEAD";
                Reply(context, 405, "Read-only access", "Only browsing and downloading are supported.");
                return;
            }
            string raw = context.Request.RawUrl.Split('?')[0];
            if (raw == "/")
            {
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
            // Browser access uses the same SMB Windows credential. Authorization is
            // enforced by NTFS when the server impersonates the signed-in account.
            var parts = new List<string>();
            for (int i = 2; i < route.Length; i++)
                if (route[i].Length > 0) parts.Add(Uri.UnescapeDataString(route[i]));
            string path = Resolve(grant.Root, parts.ToArray());
            bool isDirectory = Directory.Exists(path);
            using (var locks = new DirectoryLocks(isDirectory ? path : Path.GetDirectoryName(path)))
            {
            if (isDirectory)
            {
                string url = ShareUrl(grant);
                foreach (string part in parts) url += Uri.EscapeDataString(part) + "/";
                var html = new StringBuilder();
                html.Append("<p class='muted'>Read-only browser access</p><h1>").Append(Html(grant.Name)).Append("</h1>");
                html.Append("<p>").Append(Html("/" + String.Join("/", parts.ToArray()))).Append("</p><ul>");
                if (parts.Count > 0)
                {
                    string parent = ShareUrl(grant);
                    for (int i = 0; i < parts.Count - 1; i++) parent += Uri.EscapeDataString(parts[i]) + "/";
                    html.Append("<li><a href='").Append(Html(parent)).Append("'>← Parent folder</a></li>");
                }
                else html.Append("<li><a href='/'>All shared folders</a></li>");
                int displayed = 0;
                foreach (string child in Directory.EnumerateFileSystemEntries(path))
                {
                    if (++displayed > 5000) { html.Append("<li>Listing limited to 5,000 entries.</li>"); break; }
                    FileAttributes attributes;
                    try { attributes = File.GetAttributes(child); }
                    catch (UnauthorizedAccessException) { continue; }
                    catch (FileNotFoundException) { continue; }
                    catch (DirectoryNotFoundException) { continue; }
                    if ((attributes & FileAttributes.ReparsePoint) != 0) continue;
                    string name = Path.GetFileName(child);
                    bool directory = (attributes & FileAttributes.Directory) != 0;
                    html.Append("<li><a href='").Append(Html(url + Uri.EscapeDataString(name) + (directory ? "/" : "")));
                    html.Append("'>").Append(directory ? "📁 " : "↓ ").Append(Html(name)).Append("</a></li>");
                }
                html.Append("</ul><footer>SMB Share Manager · Local network</footer>");
                Page(context, 200, html.ToString());
            }
            else
            {
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    VerifyOpenedPath(file.SafeFileHandle, path);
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
        catch (IOException) { Reply(context, 409, "Unavailable", "The file may be busy. Try again later."); }
        finally { response.Close(); }
    }

    private static void Reply(HttpListenerContext context, int code, string title, string message)
    {
        Page(context, code, "<h1>" + Html(title) + "</h1><p>" + Html(message) + "</p>");
    }

    private static void Page(HttpListenerContext context, int code, string body)
    {
        string document = "<!doctype html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>" +
            "<title>SMB Share Manager</title><style>body{font:16px system-ui,sans-serif;max-width:850px;margin:40px auto;padding:0 20px;background:#f5f7fa;color:#192b44}" +
            "h1{font-size:30px}ul{padding:0;list-style:none;background:white;border-radius:12px}li{border-bottom:1px solid #edf0f4}" +
            "a{display:block;padding:15px;color:#145db0;text-decoration:none;overflow-wrap:anywhere}a:hover{background:#eaf2ff}" +
            "footer,.muted{color:#62748a;font-size:14px}</style></head><body>" + body + "</body></html>";
        byte[] data = Encoding.UTF8.GetBytes(document);
        context.Response.StatusCode = code;
        context.Response.ContentType = "text/html; charset=utf-8";
        context.Response.ContentLength64 = data.Length;
        if (context.Request.HttpMethod != "HEAD") context.Response.OutputStream.Write(data, 0, data.Length);
    }

    public void Dispose() { listener.Close(); }
}
