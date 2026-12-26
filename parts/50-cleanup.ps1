#region Cleanup catalog
# Only paths under these roots are ever deleted; reparse points (junctions/symlinks) are never followed.
$script:CleanRoots = @($env:windir, $env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData) | ForEach-Object { $_.TrimEnd('\') }
function Test-SafePath([string]$p) {
    $full = [IO.Path]::GetFullPath($p)
    foreach ($r in $script:CleanRoots) { if ($full.StartsWith("$r\", [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    $false
}
function Get-FilesSafe([string]$dir) {
    foreach ($e in Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue) {
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($e.PSIsContainer) { Get-FilesSafe $e.FullName } else { $e }
    }
}
function Get-CleanFiles($c) {
    $cut = (Get-Date).AddHours(-[int]$c.MinAge)
    foreach ($p in @(& $c.Paths)) {
        if (-not $p -or -not (Test-SafePath $p) -or -not (Test-Path -LiteralPath $p)) { continue }
        $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if (-not $i -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        if ($i.PSIsContainer) { Get-FilesSafe $p | Where-Object { $_.LastWriteTime -lt $cut } } elseif ($i.LastWriteTime -lt $cut) { $i }
    }
}
function Get-CleanSize($c) {
    if ($c.Size) { return (& $c.Size) }
    $cutFt = $(if ([int]$c.MinAge -gt 0) { (Get-Date).AddHours(-[int]$c.MinAge).ToFileTimeUtc() } else { [long]0 })
    [long]$sum = 0
    foreach ($p in @(& $c.Paths)) {
        if ($p -and (Test-SafePath $p)) { $sum += [WT.FastFs]::GetDirSize($p, $cutFt) }
    }
    $sum
}
function Format-Size($b) {
    if ($null -eq $b) { return '—' }
    if ($b -ge 1GB) { '{0:N1} ГБ' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N0} МБ' -f ($b / 1MB) } elseif ($b -gt 0) { '{0:N0} КБ' -f [Math]::Max(1, $b / 1KB) } else { '0' }
}
function Get-FreeBytes { [long](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace }
function Remove-PathSafe([string]$Path, [switch]$Recycle, [string]$ExtraAllowed) {
    $allowed = (Test-SafePath $Path) -or ($ExtraAllowed -and ([IO.Path]::GetFullPath($Path).TrimEnd('\') -ieq [IO.Path]::GetFullPath($ExtraAllowed).TrimEnd('\')))
    if (-not $Path -or -not $allowed -or -not (Test-Path -LiteralPath $Path)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    if ($Recycle) {
        try {
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
            if ($item.PSIsContainer) {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
            } else {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
            }
        } catch {}
    }
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $Path) {
            if ($item.PSIsContainer) { cmd /c rd /s /q "\\?\$Path" 2>&1 | Out-Null }
            else { cmd /c del /f /q "\\?\$Path" 2>&1 | Out-Null }
        }
    }
    -not (Test-Path -LiteralPath $Path)
}
function Invoke-Clean($c) {
    if ($c.Before) { & $c.Before }
    if ($c.Clean) { & $c.Clean; return }
    $cutFt = $(if ([int]$c.MinAge -gt 0) { (Get-Date).AddHours(-[int]$c.MinAge).ToFileTimeUtc() } else { [long]0 })
    # remove matched files, then empty subdirs bottom-up without deleting the listed root folders themselves
    foreach ($p in @(& $c.Paths)) {
        if (-not $p -or -not (Test-SafePath $p)) { continue }
        foreach ($f in [WT.FastFs]::GetFilesOlderThan($p, $cutFt)) {
            try { [IO.File]::Delete($f) } catch { cmd /c del /f /q "\\?\$f" 2>&1 | Out-Null }
        }
        [WT.FastFs]::RemoveEmptySubdirs($p)
    }
}
$Lad = $env:LOCALAPPDATA
$script:CleanItems = @(
    @{ Id = 'usertemp'; Title = 'Временные файлы программ'; Impact = 'none'; Default = $true; MinAge = 24
       Short = 'Рабочий мусор программ — удалять безопасно, свежие файлы не тронем'
       Desc = 'Папка TEMP вашей учётной записи. Файлы моложе суток не трогаем: их может использовать работающий установщик.'
       Paths = { $env:TEMP } }
    @{ Id = 'wintemp'; Title = 'Временные файлы Windows'; Impact = 'none'; Default = $true; MinAge = 24
       Short = 'Служебные файлы системы — можно смело очищать'
       Desc = 'Системная папка Windows\Temp. Файлы моложе суток не трогаем.'
       Paths = { "$env:windir\Temp" } }
    @{ Id = 'wucache'; Title = 'Старые файлы обновлений'; Impact = 'none'; Default = $true
       Short = 'Уже установленные пакеты обновлений просто занимают место'
       Desc = 'Пакеты уже скачанных обновлений и старые папки SoftwareDistribution.old / catroot2.old после сброса обновлений.'
       Paths = {
           @("$env:windir\SoftwareDistribution\Download") +
           @(Get-ChildItem $env:windir -Directory -Filter 'SoftwareDistribution.old-*' -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
           @(Get-ChildItem "$env:windir\System32" -Directory -Filter 'catroot2.old-*' -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
       }
       Before = { Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue } }
    @{ Id = 'docache'; Title = 'Копии обновлений для раздачи'; Impact = 'none'; Default = $true
       Short = 'Windows хранит их для других ПК — вам они не нужны'
       Desc = 'Копии обновлений, которые Windows хранит, чтобы раздавать другим ПК.'
       Paths = { "$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache" }
       Clean = { Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue } }
    @{ Id = 'wer'; Title = 'Отчёты о сбоях программ'; Impact = 'none'; Default = $true
       Short = 'Старые отчёты об ошибках — безопасно удалить'
       Desc = 'Отчёты о сбоях программ, которые Windows собирала для отправки в Microsoft.'
       Paths = { "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$Lad\Microsoft\Windows\WER" } }
    @{ Id = 'thumbs'; Title = 'Миниатюры картинок в папках'; Impact = 'none'; Default = $true
       Short = 'Эскизы пересоздадутся сами, ваши фото и видео не пострадают'
       Desc = 'Превью картинок и видео в Проводнике. Пересоздастся сам при просмотре папок (занятые файлы пропускаются).'
       Paths = { Get-ChildItem "$Lad\Microsoft\Windows\Explorer" -Filter 'thumbcache_*.db' -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } } }
    @{ Id = 'logs'; Title = 'Старые журналы обновлений'; Impact = 'none'; Default = $true; MinAge = 24
       Short = 'Технические отчёты прошлых обновлений — системе они уже не нужны'
       Desc = 'Журналы CBS и DISM от прошлых установок обновлений.'
       Paths = { "$env:windir\Logs\CBS", "$env:windir\Logs\DISM" } }
    @{ Id = 'updaters'; Title = 'Установщики прошлых обновлений'; Impact = 'none'; Default = $true; MinAge = 24
       Short = 'Остались после обновления программ — при следующем обновлении скачаются заново'
       Desc = 'Скачанные установщики обновлений программ (*-updater и SquirrelTemp). При следующем обновлении программа скачает файл заново.'
       Paths = { @(Get-ChildItem "$Lad" -Directory -Filter '*-updater' -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) + @("$Lad\SquirrelTemp") } }
    @{ Id = 'dumps'; Title = 'Файлы после синих экранов (дампы)'; Impact = 'minor'; Default = $true
       Short = 'Нужны только для разбора сбоев; если ПК работает стабильно — можно убрать'
       Desc = 'Файлы для разбора синих экранов и вылетов программ.'
       Warn = 'Не получится разобрать причину уже случившихся сбоев'
       Paths = { "$env:windir\Minidump", "$env:windir\MEMORY.DMP", "$Lad\CrashDumps" } }
    @{ Id = 'shaders'; Title = 'Кэш графики игр (шейдеры)'; Impact = 'minor'; Default = $false
       Short = 'Помогает при графических глюках; игры пересоберут кэш сами'
       Desc = 'Скомпилированные шейдеры игр DirectX, NVIDIA и AMD. Помогает при графических глюках после обновления драйвера.'
       Warn = 'Первые запуски игр будут подтормаживать, пока кэш не соберётся заново'
       Paths = { "$Lad\D3DSCache", "$Lad\NVIDIA\DXCache", "$Lad\NVIDIA\GLCache", "$Lad\AMD\DxCache", "$Lad\AMD\GLCache" } }
    @{ Id = 'browsers'; Title = 'Кэш браузеров'; Impact = 'minor'; Default = $false
       Short = 'Временные картинки сайтов; пароли, вкладки и входы останутся'
       Desc = 'Кэш Chrome, Edge, Яндекс Браузера, Brave и Firefox. Пароли, история, вкладки и вход на сайты остаются.'
       Warn = 'Закройте браузеры перед очисткой. Сайты в первый раз будут открываться медленнее'
       Paths = {
           foreach ($b in 'Google\Chrome', 'Microsoft\Edge', 'Yandex\YandexBrowser', 'BraveSoftware\Brave-Browser') {
               Get-ChildItem "$Lad\$b\User Data" -Directory -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\Cache", "$($_.FullName)\Code Cache", "$($_.FullName)\GPUCache" }
           }
           Get-ChildItem "$Lad\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\cache2" }
       } }
    @{ Id = 'appcaches'; Title = 'Кэш Discord, Telegram и Steam'; Impact = 'minor'; Default = $false
       Short = 'Временные файлы интерфейса; чаты, входы и игры не пострадают'
       Desc = 'Кэш картинок и веб-компонентов Discord, Telegram Desktop и Steam. Переписки, входы и игры не затрагиваются.'
       Warn = 'Закройте Discord, Telegram и Steam перед очисткой'
       Paths = {
           "$env:APPDATA\discord\Cache", "$env:APPDATA\discord\Code Cache", "$env:APPDATA\discord\GPUCache",
           "$env:APPDATA\Telegram Desktop\tdata\user_data\cache", "$Lad\Steam\htmlcache"
       } }
    @{ Id = 'devcaches'; Title = 'Кэш инструментов разработчика'; Impact = 'minor'; Default = $false
       Short = 'Временные пакеты npm, pip и NuGet — нужны только программистам'
       Desc = 'Кэши пакетных менеджеров npm-cache, pip и NuGet. При следующей сборке нужные пакеты скачаются заново.'
       Warn = 'Следующая установка зависимостей потребует скачивания пакетов из сети'
       Paths = { "$Lad\npm-cache", "$Lad\pip\cache", "$Lad\NuGet\v3-cache" } }
    @{ Id = 'recycle'; Title = 'Корзина'; Impact = 'breaks'; Default = $false
       Short = 'Окончательно удалит файлы, которые вы ранее отправили в Корзину'
       Desc = 'Все файлы в корзине на всех дисках.'
       Warn = 'Удалённые файлы нельзя будет восстановить'
       Paths = { }
       Size = { $sum = [long]0; foreach ($i in (New-Object -ComObject Shell.Application).NameSpace(10).Items()) { $sum += [long]$i.ExtendedProperty('Size') }; $sum }
       Clean = { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } }
    @{ Id = 'winsxs'; Title = 'Старые копии файлов Windows'; Impact = 'minor'; Default = $false
       Short = 'Освобождает гигабайты после крупных обновлений (занимает 5–15 минут)'
       Desc = 'Удаляет заменённые обновлениями версии системных файлов (DISM /StartComponentCleanup). Займёт 5–15 минут, размер станет известен после очистки.'
       Warn = 'Уже установленные обновления нельзя будет удалить'
       Paths = { }; Size = { $null }
       Clean = {
           $p = Start-Process dism.exe -ArgumentList '/Online', '/Cleanup-Image', '/StartComponentCleanup' -WindowStyle Hidden -PassThru
           while (-not $p.HasExited) { if (Get-Command Pump -ErrorAction SilentlyContinue) { Pump }; Start-Sleep -Milliseconds 300 }
       } }
)
#endregion

#region App leftovers & registry
function Get-NormalizedToken([string]$s) {
    if (-not $s) { return '' }
    ([regex]::Replace($s.ToLowerInvariant(), '[^a-z0-9а-яё]', ''))
}
function Get-InstalledAppTokens {
    $tokens = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $appxPrefixes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $add = {
        param([string]$v)
        $t = Get-NormalizedToken $v
        if ($t.Length -ge 2) { [void]$tokens.Add($t) }
    }
    $regRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($item in (Get-ItemProperty $regRoots -ErrorAction SilentlyContinue)) {
        if ($item.DisplayName) { & $add $item.DisplayName }
        if ($item.Publisher) { & $add $item.Publisher }
        if ($item.InstallLocation) {
            $loc = "$($item.InstallLocation)".Trim().Trim('"').TrimEnd('\')
            if ($loc) { & $add (Split-Path $loc -Leaf) }
        }
        foreach ($raw in @($item.DisplayIcon, $item.UninstallString)) {
            if (-not $raw) { continue }
            $s = [Environment]::ExpandEnvironmentVariables("$raw".Trim())
            if ($s -match '^"([^"]+)"' -or $s -match '^([A-Za-z]:\\[^\s]+?\.(?:exe|ico|dll))') {
                $exe = $Matches[1]
                if ($exe -match '\\(?:Program Files|Program Files \(x86\)|AppData\\Local\\Programs)\\([^\\]+)\\') {
                    & $add $Matches[1]
                }
            }
        }
    }
    $appxReg = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
    foreach ($k in (Get-ChildItem $appxReg -ErrorAction SilentlyContinue)) {
        $pref = ($k.PSChildName -split '_')[0]
        if ($pref) { [void]$appxPrefixes.Add($pref); & $add $pref }
    }
    try {
        foreach ($pkg in (Get-AppxPackage -ErrorAction SilentlyContinue)) {
            if ($pkg.PackageFamilyName) {
                $pref = ($pkg.PackageFamilyName -split '_')[0]
                if ($pref) { [void]$appxPrefixes.Add($pref); & $add $pref }
            }
            if ($pkg.Name) { & $add $pkg.Name }
        }
    } catch {}
    foreach ($dirRoot in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if (-not $dirRoot -or -not (Test-Path -LiteralPath $dirRoot)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $dirRoot -Directory -ErrorAction SilentlyContinue)) {
            & $add $d.Name
        }
    }
    @{ Tokens = $tokens; AppxPrefixes = $appxPrefixes }
}
function Get-IgnoredLeftovers {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $dir = $(if ($script:DataDir) { $script:DataDir } else { Join-Path $env:LOCALAPPDATA 'OknoTune' })
    $file = Join-Path $dir 'ignore-leftovers.json'
    if (Test-Path -LiteralPath $file) {
        try {
            $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in @($raw)) { if ($p) { [void]$set.Add("$p".TrimEnd('\')) } }
        } catch {}
    }
    ,$set
}
function Add-IgnoredLeftover([string]$Path) {
    if (-not $Path) { return }
    $dir = $(if ($script:DataDir) { $script:DataDir } else { Join-Path $env:LOCALAPPDATA 'OknoTune' })
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $file = Join-Path $dir 'ignore-leftovers.json'
    $set = Get-IgnoredLeftovers
    [void]$set.Add($Path.TrimEnd('\'))
    ConvertTo-Json -InputObject @($set) -Depth 2 | Set-Content -LiteralPath $file -Encoding UTF8
}
function Remove-IgnoredLeftover([string]$Path) {
    if (-not $Path) { return }
    $dir = $(if ($script:DataDir) { $script:DataDir } else { Join-Path $env:LOCALAPPDATA 'OknoTune' })
    $file = Join-Path $dir 'ignore-leftovers.json'
    $set = Get-IgnoredLeftovers
    [void]$set.Remove($Path.TrimEnd('\'))
    if ($set.Count) { ConvertTo-Json -InputObject @($set) -Depth 2 | Set-Content -LiteralPath $file -Encoding UTF8 }
    elseif (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
}
function Clear-IgnoredLeftovers {
    $dir = $(if ($script:DataDir) { $script:DataDir } else { Join-Path $env:LOCALAPPDATA 'OknoTune' })
    $file = Join-Path $dir 'ignore-leftovers.json'
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
}
function Get-AppLeftoverFolders {
    $idx = Get-InstalledAppTokens
    $tokens = $idx.Tokens
    $appxPrefixes = $idx.AppxPrefixes
    $ignored = Get-IgnoredLeftovers
    $whitelist = @(
        'microsoft', 'microsoft_corporation', 'windows', 'nvidia', 'nvidia corporation', 'amd', 'intel',
        'realtek', 'google', 'steam', 'valve', 'common', 'common files', 'temp', 'packages', 'package cache',
        'crashdumps', 'd3dscache', 'history', 'application data', 'apps', 'comms', 'connecteddevicesplatform',
        'peerdistrepub', 'placeholdertilelogofolder', 'publishers', 'temporary internet files', 'usoprivate',
        'usoshared', 'whesvc', 'oknotune', 'wintune', 'programs', 'squirreltemp', 'npm', 'npm-cache', 'nuget',
        'pip', 'uv', 'cache', 'cef', 'dbg', 'speech', 'wsl', 'dotnet', 'oracle', 'sun', 'java', 'git',
        'docker', 'regid.1991-06.com.microsoft', 'главное меню', 'документы', 'рабочий стол', 'шаблоны'
    )
    $out = New-Object System.Collections.ArrayList

    $pkgDir = Join-Path $env:LOCALAPPDATA 'Packages'
    if ($appxPrefixes.Count -gt 0 -and (Test-Path -LiteralPath $pkgDir)) {
        foreach ($d in (Get-ChildItem -LiteralPath $pkgDir -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($ignored.Contains($d.FullName.TrimEnd('\'))) { continue }
            if ($d.Name -match '^(Microsoft|MicrosoftWindows|windows\.|windows_ie|cr\.sb\.|ActiveSync|sandbox\.|oice_)') { continue }
            $pref = ($d.Name -split '_')[0]
            if ($appxPrefixes.Contains($pref)) { continue }
            $sz = [WT.FastFs]::GetDirSize($d.FullName, 0)
            [void]$out.Add(@{ Kind = 'msix'; Name = $d.Name; Path = $d.FullName; Root = 'Packages (MSIX)'; Size = $sz; LastWrite = $d.LastWriteTime.ToString('dd.MM.yyyy'); Checked = $true })
        }
    }

    $scanRoots = @(
        @{ Label = 'LocalAppData'; Path = $env:LOCALAPPDATA },
        @{ Label = 'Roaming'; Path = $env:APPDATA },
        @{ Label = 'ProgramData'; Path = $env:ProgramData }
    )
    foreach ($sr in $scanRoots) {
        if (-not $sr.Path -or -not (Test-Path -LiteralPath $sr.Path)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $sr.Path -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($ignored.Contains($d.FullName.TrimEnd('\'))) { continue }
            if ($d.Name -like '*-updater') { continue }
            if ($whitelist -contains $d.Name.ToLowerInvariant()) { continue }
            $norm = Get-NormalizedToken $d.Name
            if ($norm.Length -lt 2) { continue }
            $matched = $tokens.Contains($norm)
            if (-not $matched) {
                foreach ($t in $tokens) {
                    if (($norm.Length -ge 4 -and $t.Contains($norm)) -or ($t.Length -ge 4 -and $norm.Contains($t))) {
                        $matched = $true; break
                    }
                }
            }
            if ($matched) { continue }
            $sz = [WT.FastFs]::GetDirSize($d.FullName, 0)
            if ($sz -eq 0 -and $sr.Label -eq 'ProgramData') { continue }
            [void]$out.Add(@{ Kind = 'folder'; Name = $d.Name; Path = $d.FullName; Root = $sr.Label; Size = $sz; LastWrite = $d.LastWriteTime.ToString('dd.MM.yyyy'); Checked = $false })
        }
    }
    @($out.ToArray() | Sort-Object @{ Expression = { $_.Checked }; Descending = $true }, @{ Expression = { $_.Size }; Descending = $true })
}
function Resolve-CommandExe([string]$cmd) {
    if (-not $cmd) { return $null }
    $s = [Environment]::ExpandEnvironmentVariables($cmd.Trim())
    $exe = $null
    if ($s -match '^"([^"]+)"') { $exe = $Matches[1] }
    elseif ($s -match '^([A-Za-z]:\\[^\r\n]*?\.(?:exe|cmd|bat|ico))(?:\s|$|,)') { $exe = $Matches[1] }
    elseif ($s -match '^([A-Za-z]:\\[^\s]+)') { $exe = $Matches[1] }
    if (-not $exe) { return $null }
    $exe = $exe.Trim().TrimEnd(',')
    if ($exe -notmatch '^[A-Za-z]:\\') { return $null }
    $drive = $exe.Substring(0, 3)
    if (-not (Test-Path -LiteralPath $drive)) { return $null }
    $exe
}
function Get-RegistryLeftovers {
    $out = New-Object System.Collections.ArrayList
    $winDir = $env:windir.TrimEnd('\') + '\'
    $pfRoots = @($env:ProgramFiles.TrimEnd('\'), ${env:ProgramFiles(x86)}.TrimEnd('\'))

    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($rk in $runKeys) {
        $props = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -match '^PS' -or -not $prop.Name -or $prop.Name -eq '(default)') { continue }
            $exe = Resolve-CommandExe "$($prop.Value)"
            if (-not $exe -or $exe -notmatch '\.(?:exe|cmd|bat)$') { continue }
            if ($exe.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase) -or $exe -match '\\WindowsApps\\') { continue }
            if (-not (Test-Path -LiteralPath $exe)) {
                [void]$out.Add(@{ Kind = 'run'; KindLabel = 'Автозагрузка'; RegPath = $rk; NativePath = $rk; ValueName = $prop.Name; Name = $prop.Name; Details = $exe; Checked = $false })
            }
        }
    }

    foreach ($apRoot in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths')) {
        foreach ($sub in (Get-ChildItem -LiteralPath $apRoot -ErrorAction SilentlyContinue)) {
            $def = (Get-ItemProperty -LiteralPath $sub.PSPath -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
            $exe = Resolve-CommandExe "$def"
            if (-not $exe -or $exe -notmatch '\.exe$') { continue }
            if ($exe.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase) -or $exe -match '\\WindowsApps\\') { continue }
            if (-not (Test-Path -LiteralPath $exe)) {
                [void]$out.Add(@{ Kind = 'apppaths'; KindLabel = 'App Paths'; RegPath = $sub.PSPath; NativePath = $sub.Name; ValueName = $null; Name = $sub.PSChildName; Details = $exe; Checked = $false })
            }
        }
    }

    $uninstRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($ur in $uninstRoots) {
        foreach ($sub in (Get-ChildItem -LiteralPath $ur -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
            if (-not $p -or -not $p.DisplayName) { continue }
            $loc = "$($p.InstallLocation)".Trim().Trim('"').TrimEnd('\')
            if (-not $loc -or $loc -notmatch '^[A-Za-z]:\\' -or $loc.Length -le 3) { continue }
            if (-not (Test-Path -LiteralPath $loc.Substring(0, 3))) { continue }
            if ($loc.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($pfRoots -contains $loc) { continue }
            if (Test-Path -LiteralPath $loc) { continue }
            $uninst = Resolve-CommandExe "$($p.UninstallString)"
            if ($uninst -and (Test-Path -LiteralPath $uninst)) {
                if ($uninst -match '\\msiexec\.exe$' -or $uninst.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase)) {
                    $iconExe = Resolve-CommandExe "$($p.DisplayIcon)"
                    if (-not $iconExe -or (Test-Path -LiteralPath $iconExe)) { continue }
                } else {
                    continue
                }
            }
            [void]$out.Add(@{ Kind = 'uninstall'; KindLabel = 'Uninstall'; RegPath = $sub.PSPath; NativePath = $sub.Name; ValueName = $null; Name = "$($p.DisplayName)"; Details = "Нет папки: $loc"; Checked = $false })
        }
    }
    $out.ToArray()
}
function Backup-RegistryKey([string]$NativeRegPath, [string]$BackupDir, [string]$SafeName) {
    if (-not $NativeRegPath) { return $null }
    $regArg = $NativeRegPath -replace '^HKEY_LOCAL_MACHINE\\', 'HKLM\' -replace '^HKEY_CURRENT_USER\\', 'HKCU\' -replace '^HKLM:\\', 'HKLM\' -replace '^HKCU:\\', 'HKCU\'
    if ($regArg -notmatch '^(?:HKLM|HKCU)\\') { return $null }
    if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null }
    $cleanName = [regex]::Replace($SafeName, '[^a-zA-Z0-9а-яА-ЯёЁ._-]', '_')
    if (-not $cleanName) { $cleanName = 'key' }
    if ($cleanName.Length -gt 60) { $cleanName = $cleanName.Substring(0, 60) }
    $outFile = Join-Path $BackupDir ($cleanName + '.reg')
    & reg.exe export $regArg $outFile /y 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $outFile)) { $outFile } else { $null }
}
function Get-UninstallableApps {
    $roots = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; IsUser = $false },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; IsUser = $false },
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; IsUser = $true }
    )
    $list = New-Object System.Collections.ArrayList
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in $roots) {
        foreach ($sub in (Get-ChildItem -LiteralPath $r.Path -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
            if (-not $p -or -not $p.DisplayName -or $p.SystemComponent -eq 1 -or $p.ParentKeyName) { continue }
            $uninst = $(if ($p.UninstallString) { "$($p.UninstallString)" } elseif ($p.QuietUninstallString) { "$($p.QuietUninstallString)" } else { '' })
            if (-not $uninst) { continue }
            $name = "$($p.DisplayName)".Trim()
            if (-not $name -or -not $seen.Add("$name|$($p.DisplayVersion)")) { continue }
            $loc = "$($p.InstallLocation)".Trim().Trim('"').TrimEnd('\')
            $sz = $(if ($p.EstimatedSize) { [long]$p.EstimatedSize * 1KB } else { [long]0 })
            [void]$list.Add([pscustomobject]@{
                Name = $name; Publisher = "$($p.Publisher)".Trim(); Version = "$($p.DisplayVersion)".Trim()
                SizeBytes = $sz; InstallLocation = $loc; UninstallString = $uninst
                RegPath = $sub.PSPath; NativePath = $sub.Name; IsUser = $r.IsUser
            })
        }
    }
    @($list.ToArray() | Sort-Object Name)
}
function Find-AppTailLeftovers($app) {
    $terms = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $rawName = $app.Name -replace '\s*\([^)]*\)\s*', ' ' -replace '\s+\d+(\.\d+)+.*$', ''
    foreach ($cand in @($app.Name, $rawName, $(if ($app.InstallLocation) { Split-Path $app.InstallLocation -Leaf }))) {
        $t = Get-NormalizedToken $cand
        if ($t.Length -ge 4) { [void]$terms.Add($t) }
    }
    $skip = @('microsoft', 'windows', 'google', 'nvidia', 'amd', 'intel', 'realtek', 'steam', 'valve', 'common', 'common files', 'temp', 'packages', 'oknotune', 'wintune', 'programs', 'cache', 'npm-cache', 'nuget', 'pip')
    $folders = New-Object System.Collections.ArrayList
    $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $loc = $app.InstallLocation
    if ($loc -and $loc -match '^[A-Za-z]:\\.+\\.' -and (Test-Path -LiteralPath $loc)) {
        $winDir = $env:windir.TrimEnd('\') + '\'
        $pfRoots = @($env:ProgramFiles.TrimEnd('\'), ${env:ProgramFiles(x86)}.TrimEnd('\'), (Join-Path $env:LOCALAPPDATA 'Programs'))
        if (-not $loc.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase) -and ($pfRoots -notcontains $loc)) {
            $item = Get-Item -LiteralPath $loc -Force -ErrorAction SilentlyContinue
            if ($item -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                $sz = [WT.FastFs]::GetDirSize($loc, 0)
                [void]$seenDirs.Add($loc)
                [void]$folders.Add(@{ Kind = 'installdir'; Name = (Split-Path $loc -Leaf); Path = $loc; Root = 'Папка установки'; Size = $sz; LastWrite = $item.LastWriteTime.ToString('dd.MM.yyyy'); Checked = $true; ExtraAllowed = $loc })
            }
        }
    }
    $roots = @(
        @{ Label = 'LocalAppData'; Path = $env:LOCALAPPDATA },
        @{ Label = 'Roaming'; Path = $env:APPDATA },
        @{ Label = 'ProgramData'; Path = $env:ProgramData },
        @{ Label = 'Packages (MSIX)'; Path = (Join-Path $env:LOCALAPPDATA 'Packages') }
    )
    foreach ($sr in $roots) {
        if (-not $sr.Path -or -not (Test-Path -LiteralPath $sr.Path)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $sr.Path -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($seenDirs.Contains($d.FullName)) { continue }
            if ($skip -contains $d.Name.ToLowerInvariant()) { continue }
            $dn = Get-NormalizedToken $d.Name
            if ($dn.Length -lt 3) { continue }
            $hit = $false
            foreach ($t in $terms) {
                if ($dn -eq $t -or ($dn.Length -ge 4 -and $t.Contains($dn)) -or ($t.Length -ge 4 -and $dn.Contains($t))) { $hit = $true; break }
            }
            if (-not $hit) { continue }
            $sz = [WT.FastFs]::GetDirSize($d.FullName, 0)
            [void]$folders.Add(@{ Kind = 'folder'; Name = $d.Name; Path = $d.FullName; Root = $sr.Label; Size = $sz; LastWrite = $d.LastWriteTime.ToString('dd.MM.yyyy'); Checked = $false })
        }
    }
    $regMatches = New-Object System.Collections.ArrayList
    foreach ($r in @(Get-RegistryLeftovers)) {
        $rn = Get-NormalizedToken $r.Name
        foreach ($t in $terms) {
            if ($rn -and ($rn.Contains($t) -or $t.Contains($rn))) { [void]$regMatches.Add($r); break }
        }
    }
    @{ Folders = $folders.ToArray(); Reg = $regMatches.ToArray() }
}
function Get-UninstallableStoreApps {
    $list = New-Object System.Collections.ArrayList
    $sysRx = '^(Microsoft\.Windows\.|MicrosoftWindows\.|Microsoft\.VCLibs|Microsoft\.UI\.Xaml|Microsoft\.NET\.|Microsoft\.DirectX|Microsoft\.DesktopAppInstaller|Microsoft\.Services\.Store|Microsoft\.StorePurchaseApp|Microsoft\.AAD|Microsoft\.AccountsControl|Microsoft\.AsyncTextService|Microsoft\.BioEnrollment|Microsoft\.CredDialogHost|Microsoft\.ECApp|Microsoft\.LockApp|Microsoft\.SecHealthUI|Microsoft\.Win32WebViewHost|Windows\.|windows\.)'
    try {
        foreach ($p in (Get-AppxPackage -ErrorAction SilentlyContinue)) {
            if ($p.IsFramework -or $p.NonRemovable -or $p.SignatureKind -eq 'System') { continue }
            if (-not $p.Name -or $p.Name -match $sysRx) { continue }
            $pub = "$($p.Publisher)".Trim()
            if ($pub -match '^CN=([^,]+)') { $pub = $Matches[1] }
            $pkgData = Join-Path $env:LOCALAPPDATA ("Packages\" + $p.PackageFamilyName)
            $loc = $(if (Test-Path -LiteralPath $pkgData) { $pkgData } else { $p.InstallLocation })
            [void]$list.Add([pscustomobject]@{
                Name = $p.Name; Publisher = $pub; Version = "$($p.Version)"; SizeBytes = [long]0
                InstallLocation = $loc; PackageFullName = $p.PackageFullName; PackageFamilyName = $p.PackageFamilyName; IsStore = $true
            })
        }
    } catch {}
    @($list.ToArray() | Sort-Object Name)
}
function Get-HeavyUserFolders($sync) {
    $targets = New-Object System.Collections.ArrayList
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($sub in 'Downloads', 'Videos', 'Desktop', 'Documents', 'Pictures', 'Music', '.cache') {
        $p = Join-Path $env:USERPROFILE $sub
        if (Test-Path -LiteralPath $p) {
            $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if ($i -and -not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $seen.Add($i.FullName)) {
                [void]$targets.Add(@{ Name = $i.Name; Path = $i.FullName; Root = 'Профиль' })
            }
        }
    }
    foreach ($sr in @(@{ Label = 'LocalAppData'; Path = $env:LOCALAPPDATA }, @{ Label = 'Roaming'; Path = $env:APPDATA })) {
        if (-not $sr.Path -or -not (Test-Path -LiteralPath $sr.Path)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $sr.Path -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($d.Name -in 'Temp', 'Packages', 'Microsoft') { continue }
            if ($seen.Add($d.FullName)) { [void]$targets.Add(@{ Name = $d.Name; Path = $d.FullName; Root = $sr.Label }) }
        }
    }
    $out = New-Object System.Collections.ArrayList
    $tot = [Math]::Max(1, $targets.Count); $idx = 0
    foreach ($t in $targets) {
        $idx++; if ($sync) { $sync.Value = 100 * $idx / $tot; $sync.Text = $t.Name }
        $sz = [WT.FastFs]::GetDirSizeParallel($t.Path)
        if ($sz -ge 50MB) { [void]$out.Add(@{ Name = $t.Name; Path = $t.Path; Root = $t.Root; Size = $sz }) }
    }
    @($out.ToArray() | Sort-Object @{ Expression = { $_.Size }; Descending = $true } | Select-Object -First 15)
}
function Get-LeftoverCleanCards($sync) {
    function Step([int]$v, [string]$t) { if ($sync) { $sync.Value = $v; $sync.Text = $t } }
    $cards = New-Object System.Collections.Generic.List[object]
    Step 20 'Поиск остатков удалённых приложений…'
    $folders = @(Get-AppLeftoverFolders)
    $totalBytes = [long]0
    foreach ($f in $folders) { $totalBytes += [long]$f.Size }
    $cards.Add(@{
        Kind = 'Остатки приложений'; Action = 'leftovers'; Items = $folders; Buttons = @()
        Title = $(if ($folders.Count) { "Найдено: $($folders.Count) ($(Format-Size $totalBytes))" } else { 'Остатков не найдено' })
        Details = 'Папки удалённых программ и MSIX-пакетов в AppData и ProgramData. Удаляются в Корзину.'
    })
    Step 75 'Проверка битых записей реестра…'
    $regItems = @(Get-RegistryLeftovers)
    $cards.Add(@{
        Kind = 'Хвосты в реестре'; Action = 'regleftovers'; Items = $regItems; Buttons = @()
        Title = $(if ($regItems.Count) { "Найдено: $($regItems.Count)" } else { 'Битых записей не найдено' })
        Details = 'Битые записи автозагрузки, App Paths и Uninstall, ссылающиеся на несуществующие файлы. Перед удалением сохраняется .reg-бэкап.'
    })
    Step 100 'Готово'
    $cards
}
#endregion
