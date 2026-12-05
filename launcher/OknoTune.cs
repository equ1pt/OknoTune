// OknoTune.exe: launches immediately using the newer of the embedded script or a cached update (%LocalAppData%\OknoTune\latest.ps1).
// Background update checks with SHA-256 verification run inside the app window. Built by build.ps1 with csc.exe (C# 5).
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

static class Launcher
{
    static Version VersionOf(byte[] script)
    {
        if (script == null) return null;
        Match m = Regex.Match(Encoding.UTF8.GetString(script), @"\$script:Version = '([\d.]+)'");
        return m.Success ? new Version(m.Groups[1].Value) : null;
    }

    static byte[] Embedded()
    {
        using (Stream s = typeof(Launcher).Assembly.GetManifestResourceStream("OknoTune.ps1"))
        using (MemoryStream ms = new MemoryStream())
        {
            s.CopyTo(ms);
            return ms.ToArray();
        }
    }

    static byte[] CachedUpdate()
    {
        try
        {
            string p = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OknoTune", "latest.ps1");
            return File.Exists(p) ? File.ReadAllBytes(p) : null;
        }
        catch { return null; }
    }

    [STAThread]
    static int Main()
    {
        try
        {
            byte[] script = Embedded();
            Version local = VersionOf(script);
            byte[] cached = CachedUpdate();
            Version cachedVer = VersionOf(cached);
            if (cachedVer != null && (local == null || cachedVer > local)) script = cached;

            string dir = Path.Combine(Path.GetTempPath(), "OknoTune");
            Directory.CreateDirectory(dir);
            string file = Path.Combine(dir, "OknoTune.ps1");
            File.WriteAllBytes(file, script);

            ProcessStartInfo psi = new ProcessStartInfo("powershell.exe",
                "-NoProfile -ExecutionPolicy Bypass -STA -File \"" + file + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            Process.Start(psi);
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show(e.Message, "OknoTune", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
