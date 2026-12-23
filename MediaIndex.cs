// SMB Share Manager | MediaIndex.cs
// Author: Najam Khalil
// Persist account-scoped media listings with the SQLite library included in Windows.

using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;

// One row per folder lets a notification invalidate just the affected listing.
// The database lives beside browser.json, outside the shared folders. Only the
// host opens it. Shared files are always accessed under the requesting identity.
internal sealed class MediaIndexStore : IDisposable
{
    private const string Library = "winsqlite3.dll";
    private const CallingConvention C = CallingConvention.Cdecl;
    private readonly object gate = new object();
    private IntPtr db;

    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, CallingConvention = C, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int sqlite3_open16(string path, out IntPtr handle);
    [DllImport(Library, CallingConvention = C)]
    private static extern int sqlite3_close(IntPtr handle);
    [DllImport(Library, CallingConvention = C)]
    private static extern int sqlite3_busy_timeout(IntPtr handle, int milliseconds);
    [DllImport(Library, CallingConvention = C, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int sqlite3_prepare16_v2(IntPtr handle, string sql, int bytes, out IntPtr statement, IntPtr tail);
    [DllImport(Library, CallingConvention = C, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int sqlite3_bind_text16(IntPtr statement, int index, string value, int bytes, IntPtr destructor);
    [DllImport(Library, CallingConvention = C)]
    private static extern int sqlite3_step(IntPtr statement);
    [DllImport(Library, CallingConvention = C)]
    private static extern IntPtr sqlite3_column_text16(IntPtr statement, int column);
    [DllImport(Library, CallingConvention = C)]
    private static extern int sqlite3_finalize(IntPtr statement);

    private static void Check(int code)
    {
        if (code != 0) throw new IOException("Media index SQLite error " + code);
    }

    public static MediaIndexStore Open(string directory)
    {
        var store = new MediaIndexStore();
        try
        {
            string path = Path.Combine(directory, "media-index.sqlite");
            if (File.Exists(path) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("The media index cannot be a link.");
            Check(sqlite3_open16(path, out store.db));
            Check(sqlite3_busy_timeout(store.db, 1000));
            store.Execute("CREATE TABLE IF NOT EXISTS folders_v1 (" +
                "scope TEXT NOT NULL, folder TEXT NOT NULL, stamp TEXT NOT NULL, data TEXT NOT NULL, " +
                "saved INTEGER NOT NULL, PRIMARY KEY(scope, folder)) WITHOUT ROWID");
            store.Execute("DELETE FROM folders_v1 WHERE saved < strftime('%s','now','-90 days')");
            return store;
        }
        catch (Exception e)
        {
            store.Dispose();
            if (!(e is IOException || e is UnauthorizedAccessException ||
                e is DllNotFoundException || e is EntryPointNotFoundException)) throw;
            return null;
        }
    }

    private string Execute(string sql, params string[] args)
    {
        IntPtr statement;
        Check(sqlite3_prepare16_v2(db, sql, -1, out statement, IntPtr.Zero));
        try
        {
            for (int i = 0; i < args.Length; i++)
                Check(sqlite3_bind_text16(statement, i + 1, args[i], -1, new IntPtr(-1)));
            int result = sqlite3_step(statement);
            if (result == 100) return Marshal.PtrToStringUni(sqlite3_column_text16(statement, 0));
            if (result != 101) Check(result);
            return null;
        }
        finally { sqlite3_finalize(statement); }
    }

    private string Query(string sql, params string[] args)
    {
        lock (gate)
        {
            if (db == IntPtr.Zero) return null;
            using (WindowsIdentity.Impersonate(IntPtr.Zero))
            {
                try { return Execute(sql, args); }
                catch (IOException) { Dispose(); return null; }
            }
        }
    }

    public string Read(string scope, string folder, string stamp)
    {
        return Query("SELECT data FROM folders_v1 WHERE scope=? AND folder=? AND stamp=?", scope, folder, stamp);
    }

    public bool Save(string scope, string folder, string stamp, string data)
    {
        lock (gate)
        {
            Query("INSERT OR REPLACE INTO folders_v1 VALUES(?,?,?,?,strftime('%s','now'))", scope, folder, stamp, data);
            // Query closes the connection on a failed write. Never report
            // memory-only results as available after a restart.
            return db != IntPtr.Zero;
        }
    }

    public void Forget(string scope, string folder)
    {
        Query("DELETE FROM folders_v1 WHERE scope=? AND folder=?", scope, folder);
    }

    public void ForgetShare(string scope)
    {
        Query("DELETE FROM folders_v1 WHERE scope=?", scope);
    }

    public void Dispose()
    {
        lock (gate)
        {
            if (db == IntPtr.Zero) return;
            sqlite3_close(db);
            db = IntPtr.Zero;
        }
    }
}
