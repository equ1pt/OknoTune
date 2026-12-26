#region Registry / services / tasks helpers
if (-not ('WT.FastFs' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace WT
{
    public static class Native
    {
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    }

    public static class Disp
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
            public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
            public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
            public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
            public short dmLogPixels;
            public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
            public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);
    }

    public static class FastFs
    {
        private const uint INVALID_FILE_ATTRIBUTES = 0xFFFFFFFF;
        private const uint FILE_ATTRIBUTE_DIRECTORY = 0x10;
        private const uint FILE_ATTRIBUTE_REPARSE_POINT = 0x400;
        private const int FindExInfoBasic = 1;
        private const int FindExSearchNameMatch = 0;
        private const int FIND_FIRST_EX_LARGE_FETCH = 2;
        private static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        [StructLayout(LayoutKind.Sequential)]
        private struct WIN32_FILETIME
        {
            public uint dwLowDateTime;
            public uint dwHighDateTime;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WIN32_FIND_DATAW
        {
            public uint dwFileAttributes;
            public WIN32_FILETIME ftCreationTime;
            public WIN32_FILETIME ftLastAccessTime;
            public WIN32_FILETIME ftLastWriteTime;
            public uint nFileSizeHigh;
            public uint nFileSizeLow;
            public uint dwReserved0;
            public uint dwReserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string cFileName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)]
            public string cAlternateFileName;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr FindFirstFileExW(string lpFileName, int fInfoLevelId, out WIN32_FIND_DATAW lpFindFileData, int fSearchOp, IntPtr lpSearchFilter, int dwAdditionalFlags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool FindNextFileW(IntPtr hFindFile, out WIN32_FIND_DATAW lpFindFileData);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool FindClose(IntPtr hFindFile);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFileAttributesW(string lpFileName);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool RemoveDirectoryW(string lpPathName);

        private static string NormalizeLongPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return path;
            if (path.StartsWith(@"\\?\")) return path;
            string full = Path.GetFullPath(path);
            if (full.StartsWith(@"\\?\")) return full;
            if (full.StartsWith(@"\\")) return @"\\?\UNC\" + full.Substring(2);
            return @"\\?\" + full;
        }

        private static string StripLongPrefix(string path)
        {
            if (path.StartsWith(@"\\?\UNC\")) return @"\\" + path.Substring(8);
            if (path.StartsWith(@"\\?\")) return path.Substring(4);
            return path;
        }

        private static string CombineLong(string dir, string name)
        {
            return dir.EndsWith("\\") ? dir + name : dir + "\\" + name;
        }

        private static long ToFileTimeUtc(WIN32_FILETIME ft)
        {
            return (((long)ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
        }

        private static long ToFileSize(WIN32_FIND_DATAW fd)
        {
            return (((long)fd.nFileSizeHigh) << 32) | fd.nFileSizeLow;
        }

        private static long GetDirSizeLong(string longRoot, long cutoffFileTimeUtc)
        {
            long total = 0;
            Stack<string> stack = new Stack<string>();
            stack.Push(longRoot);
            WIN32_FIND_DATAW fd;
            while (stack.Count > 0)
            {
                string cur = stack.Pop();
                IntPtr h = FindFirstFileExW(CombineLong(cur, "*"), FindExInfoBasic, out fd, FindExSearchNameMatch, IntPtr.Zero, FIND_FIRST_EX_LARGE_FETCH);
                if (h == INVALID_HANDLE_VALUE) continue;
                try
                {
                    do
                    {
                        string name = fd.cFileName;
                        if (name == "." || name == "..") continue;
                        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) continue;
                        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
                        {
                            stack.Push(CombineLong(cur, name));
                        }
                        else if (cutoffFileTimeUtc == 0 || ToFileTimeUtc(fd.ftLastWriteTime) < cutoffFileTimeUtc)
                        {
                            total += ToFileSize(fd);
                        }
                    }
                    while (FindNextFileW(h, out fd));
                }
                finally
                {
                    FindClose(h);
                }
            }
            return total;
        }

        public static long GetDirSize(string path, long cutoffFileTimeUtc)
        {
            if (string.IsNullOrEmpty(path)) return 0;
            string longPath;
            try { longPath = NormalizeLongPath(path); } catch { return 0; }
            uint attrs = GetFileAttributesW(longPath);
            if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return 0;
            if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0)
            {
                WIN32_FIND_DATAW fd;
                IntPtr h = FindFirstFileExW(longPath, FindExInfoBasic, out fd, FindExSearchNameMatch, IntPtr.Zero, 0);
                if (h == INVALID_HANDLE_VALUE) return 0;
                FindClose(h);
                if (cutoffFileTimeUtc == 0 || ToFileTimeUtc(fd.ftLastWriteTime) < cutoffFileTimeUtc)
                    return ToFileSize(fd);
                return 0;
            }
            return GetDirSizeLong(longPath, cutoffFileTimeUtc);
        }

        public static long GetDirSizeParallel(string path)
        {
            if (string.IsNullOrEmpty(path)) return 0;
            string longPath;
            try { longPath = NormalizeLongPath(path); } catch { return 0; }
            uint attrs = GetFileAttributesW(longPath);
            if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return 0;
            if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) return GetDirSize(path, 0);

            long total = 0;
            List<string> subDirs = new List<string>();
            WIN32_FIND_DATAW fd;
            IntPtr h = FindFirstFileExW(CombineLong(longPath, "*"), FindExInfoBasic, out fd, FindExSearchNameMatch, IntPtr.Zero, FIND_FIRST_EX_LARGE_FETCH);
            if (h == INVALID_HANDLE_VALUE) return 0;
            try
            {
                do
                {
                    string name = fd.cFileName;
                    if (name == "." || name == "..") continue;
                    if ((fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) continue;
                    if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
                        subDirs.Add(CombineLong(longPath, name));
                    else
                        total += ToFileSize(fd);
                }
                while (FindNextFileW(h, out fd));
            }
            finally
            {
                FindClose(h);
            }

            if (subDirs.Count > 0)
            {
                ParallelOptions opts = new ParallelOptions();
                opts.MaxDegreeOfParallelism = Math.Min(Environment.ProcessorCount, 4);
                Parallel.ForEach(subDirs, opts, delegate(string d)
                {
                    Interlocked.Add(ref total, GetDirSizeLong(d, 0));
                });
            }
            return total;
        }

        public static List<string> GetFilesOlderThan(string path, long cutoffFileTimeUtc)
        {
            List<string> result = new List<string>();
            if (string.IsNullOrEmpty(path)) return result;
            string longPath;
            try { longPath = NormalizeLongPath(path); } catch { return result; }
            uint attrs = GetFileAttributesW(longPath);
            if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return result;
            if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0)
            {
                WIN32_FIND_DATAW fd;
                IntPtr h = FindFirstFileExW(longPath, FindExInfoBasic, out fd, FindExSearchNameMatch, IntPtr.Zero, 0);
                if (h != INVALID_HANDLE_VALUE)
                {
                    FindClose(h);
                    if (cutoffFileTimeUtc == 0 || ToFileTimeUtc(fd.ftLastWriteTime) < cutoffFileTimeUtc)
                        result.Add(StripLongPrefix(longPath));
                }
                return result;
            }

            Stack<string> stack = new Stack<string>();
            stack.Push(longPath);
            WIN32_FIND_DATAW entry;
            while (stack.Count > 0)
            {
                string cur = stack.Pop();
                IntPtr h = FindFirstFileExW(CombineLong(cur, "*"), FindExInfoBasic, out entry, FindExSearchNameMatch, IntPtr.Zero, FIND_FIRST_EX_LARGE_FETCH);
                if (h == INVALID_HANDLE_VALUE) continue;
                try
                {
                    do
                    {
                        string name = entry.cFileName;
                        if (name == "." || name == "..") continue;
                        if ((entry.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) continue;
                        string fullChild = CombineLong(cur, name);
                        if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
                        {
                            stack.Push(fullChild);
                        }
                        else if (cutoffFileTimeUtc == 0 || ToFileTimeUtc(entry.ftLastWriteTime) < cutoffFileTimeUtc)
                        {
                            result.Add(StripLongPrefix(fullChild));
                        }
                    }
                    while (FindNextFileW(h, out entry));
                }
                finally
                {
                    FindClose(h);
                }
            }
            return result;
        }

        public static void RemoveEmptySubdirs(string root)
        {
            if (string.IsNullOrEmpty(root)) return;
            string longRoot;
            try { longRoot = NormalizeLongPath(root); } catch { return; }
            uint attrs = GetFileAttributesW(longRoot);
            if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 || (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) return;

            List<string> subdirs = new List<string>();
            Stack<string> stack = new Stack<string>();
            stack.Push(longRoot);
            WIN32_FIND_DATAW fd;
            while (stack.Count > 0)
            {
                string cur = stack.Pop();
                IntPtr h = FindFirstFileExW(CombineLong(cur, "*"), FindExInfoBasic, out fd, FindExSearchNameMatch, IntPtr.Zero, FIND_FIRST_EX_LARGE_FETCH);
                if (h == INVALID_HANDLE_VALUE) continue;
                try
                {
                    do
                    {
                        string name = fd.cFileName;
                        if (name == "." || name == "..") continue;
                        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) continue;
                        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
                        {
                            string sub = CombineLong(cur, name);
                            subdirs.Add(sub);
                            stack.Push(sub);
                        }
                    }
                    while (FindNextFileW(h, out fd));
                }
                finally
                {
                    FindClose(h);
                }
            }

            subdirs.Sort(delegate(string a, string b) { return b.Length.CompareTo(a.Length); });
            for (int i = 0; i < subdirs.Count; i++)
            {
                RemoveDirectoryW(subdirs[i]);
            }
        }
    }
}
'@
}
function Open-Key([string]$p, [bool]$create, [bool]$writable = $true) {
    $hive, $sub = $p -split ':\\', 2
    if (-not $sub) { return $null }
    $root = if ($hive -eq 'HKLM') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    if ($create) { $root.CreateSubKey($sub) } else { $root.OpenSubKey($sub, $writable) }
}
function Get-RegRaw([string]$p, [string]$n) {
    $hive, $sub = $p -split ':\\', 2
    if (-not $sub) { return $null }
    $root = if ($hive -eq 'HKLM') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $k = $root.OpenSubKey($sub)
    if (-not $k) { return $null }
    try {
        $v = $k.GetValue($n, $null, 'DoNotExpandEnvironmentNames')
        if ($null -eq $v) { return $null }
        [pscustomobject]@{ Value = (Format-RegVal $v); Kind = "$($k.GetValueKind($n))" }
    } finally { $k.Close() }
}
function Format-RegVal($v) {
    if ($v -is [byte[]]) { return ([BitConverter]::ToString($v) -replace '-', '') }
    if ($v -is [int] -and $v -lt 0) { return [string]([long]$v + 4294967296) }
    "$v"
}
function Set-Reg([string]$p, [string]$n, $v, [string]$kind) {
    $k = Open-Key $p $true
    if (-not $k) { throw "Нет доступа к ключу реестра: $p" }
    try {
        switch ($kind) {
            'String'       { $k.SetValue($n, [string]$v, 'String') }
            'ExpandString' { $k.SetValue($n, [string]$v, 'ExpandString') }
            'QWord'        { $k.SetValue($n, [long]$v, 'QWord') }
            'Binary'       { if ($v -is [byte[]]) { $b = $v } else { $b = New-Object byte[] ("$v".Length / 2); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte("$v".Substring(2 * $i, 2), 16) } }; $k.SetValue($n, $b, 'Binary') }
            default        { $k.SetValue($n, [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]"$v"), 0), 'DWord') }
        }
    } finally { $k.Close() }
}
function Remove-Reg([string]$p, [string]$n) {
    $k = Open-Key $p $false
    if ($k) { $k.DeleteValue($n, $false); $k.Close() }
}
function Get-SvcStart([string]$s) {
    $x = Get-Service -Name $s -ErrorAction SilentlyContinue
    if ($x) { "$($x.StartType)" }
}
function Set-SvcStart([string]$s, [string]$mode) {
    if ($mode -eq 'Disabled') { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
    try { Set-Service -Name $s -StartupType $mode -ErrorAction Stop }
    catch {
        # some services refuse Set-Service; the Start value works for them
        $n = @{ Automatic = 2; Manual = 3; Disabled = 4 }[$mode]
        Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\$s" 'Start' $n 'DWord'
    }
}
function Set-TaskEnabled([string]$full, [bool]$enabled) {
    $i = $full.LastIndexOf('\')
    $tp = $full.Substring(0, $i + 1); $tn = $full.Substring($i + 1)
    if ($enabled) { Enable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null }
    else { Disable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null }
}
$GuidRx = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
$FastPlanRx = 'Ultimate Performance|High performance|Максимальная производительность|Высокая производительность'
$UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'; $UsbSet = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
#endregion
