#region Cards and list
$script:ListBuilt = $false
function Ensure-ListBuilt {
    if ($script:ListBuilt) { return }
    Build-List
    $script:ListBuilt = $true
    Reset-Toggles
}
function Update-Card($it) {
    if (-not $it.Card) { return }
    $pending = Test-Pending $it
    if ($it.Appx -and $it.State -eq 'on') { $it.Toggle.IsEnabled = $false }
    $txt = switch ($it.State) {
        'on'      { if ($it.Appx) { 'Удалено' } elseif ($it.Enables) { 'Включено' } else { 'Отключено' } }
        'partial' { if ($it.Enables) { 'Включено частично' } else { 'Отключено частично' } }
        default   { if ($it.Appx) { 'Установлено' } elseif ($it.Enables) { 'Отключено в системе' } else { 'Включено в системе' } }
    }
    $col = switch ($it.State) { 'on' { '#4ADE80' } 'partial' { '#E3B341' } default { '#6B7380' } }
    if ($pending) { $txt += "  →  будет: $(Get-Verb $it -Done)"; $col = '#7FA8FF' }
    $it.StatusTb.Text = $txt
    $it.StatusTb.Foreground = Brush $col
    $it.Card.BorderBrush = Brush $(if ($pending) { '#4F8CFF' } else { '#232831' })
}
function Update-Pending {
    if (-not $script:ListBuilt) {
        foreach ($c in $script:NavItems.Keys) { $script:NavItems[$c].Badge.Visibility = 'Collapsed' }
        $script:BtnApply.IsEnabled = $false
        $script:BtnApply.Content = 'Проверить и применить'
        return
    }
    $total = 0; $byCat = @{}
    foreach ($it in $script:Items) {
        Update-Card $it
        if (Test-Pending $it) { $total++; $byCat[$it.Cat] = 1 + [int]$byCat[$it.Cat] }
    }
    $byCat['Все'] = $total
    foreach ($c in $script:NavItems.Keys) {
        $nav = $script:NavItems[$c]; $n = [int]$byCat[$c]
        $nav.Badge.Visibility = $(if ($n) { 'Visible' } else { 'Collapsed' })
        $nav.BadgeT.Text = "$n"
    }
    $script:BtnApply.IsEnabled = $total -gt 0
    $script:BtnApply.Content = $(if ($total) { "Проверить и применить ($total)" } else { 'Проверить и применить' })
}
function Update-View {
    $q = $script:Search.Text.Trim()
    $all = $script:CurCat -eq 'Все'
    foreach ($h in $script:Headers.Values) { $h.Visibility = 'Collapsed' }
    # видимые плитки раскладываем заново, иначе на месте скрытых остались бы дыры
    foreach ($g in $script:CatGrids.Values) { $g.Children.Clear() }
    $shown = 0; $on = 0; $hiddenExpert = 0
    $showExpert = [bool]$script:ChipExpert.IsChecked
    foreach ($it in $script:Items) {
        $text = "$($it.Title) $($it.Short) $($it.Desc) $($it.Warn)"
        $baseVis = ($all -or $it.Cat -eq $script:CurCat) -and
                   (-not $q -or $text.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) -and
                   (-not $script:ChipPending.IsChecked -or $it.State -ne 'on') -and
                   (-not $script:ChipSafe.IsChecked -or $it.Impact -eq 'none') -and
                   (-not $script:ChipReboot.IsChecked -or $it.Reboot)
        $vis = $baseVis
        if ($vis -and $it.Expert -and -not $showExpert -and -not $q -and -not (Test-Pending $it)) {
            $vis = $false
            $hiddenExpert++
        }
        $it.Card.Visibility = $(if ($vis) { 'Visible' } else { 'Collapsed' })
        if ($vis) { $shown++; if ($it.State -eq 'on') { $on++ }; $script:Headers[$it.Cat].Visibility = 'Visible'; Add-Tile2 $script:CatGrids[$it.Cat] $it.Card }
    }
    $script:Heading.Text = $(if ($all) { 'Все настройки' } else { $script:CurCat })
    $sub = $(if ($shown) { "Показано: $shown  ·  настроено: $on" } else { 'Ничего не найдено. Попробуйте снять фильтры.' })
    if ($hiddenExpert -gt 0) { $sub += "  ·  скрыто сложных: $hiddenExpert (включите «Сложные и системные»)" }
    $script:SubHeading.Text = $sub
}
function Reset-Toggles { foreach ($it in $script:Items) { if ($it.Toggle) { $it.Toggle.IsChecked = Get-ToggleForApply $it ($it.State -eq 'on') } } }
function Build-List {
    $byCat = @{}
    foreach ($it in $script:Items) {
        if (-not $byCat.ContainsKey($it.Cat)) { $byCat[$it.Cat] = New-Object System.Collections.Generic.List[object] }
        $byCat[$it.Cat].Add($it)
    }
    foreach ($cat in $Cats.Keys) {
        $inCat = $byCat[$cat]
        if (-not $inCat -or -not $inCat.Count) { continue }
        $h = New-Xaml $HeaderXaml
        $h.FindName('L').Text = $cat.ToUpper()
        $all = $h.FindName('All'); $all.Style = $script:Styles.Link; $all.Tag = $cat
        $all.Content = $(if ($cat -eq 'Приложения') { 'Удалить всё в разделе' } elseif (@($inCat | Where-Object { $_.Enables }).Count -gt 0) { 'Оптимизировать всё в разделе' } else { 'Отключить всё в разделе' })
        $all.Add_Click({
            foreach ($x in $script:Items) { if ($x.Cat -eq $this.Tag -and $x.Card.Visibility -eq 'Visible' -and $x.Toggle.IsEnabled) { $x.Toggle.IsChecked = Get-ToggleForApply $x $true } }
            Update-Pending
        })
        if ($cat -eq 'Игры') {
            $fsoBtn = New-Object Windows.Controls.Button
            $fsoBtn.Content = 'FSO для игры…'
            $fsoBtn.Style = $script:Styles.Link
            $fsoBtn.Margin = '0,0,16,0'
            $fsoBtn.ToolTip = 'Отключить полноэкранные оптимизации Windows для конкретной игры (.exe)'
            $fsoBtn.Add_Click({ Show-FsoOverlay })
            $h.FindName('RightBtns').Children.Insert(0, $fsoBtn)
        }
        if (-not $script:Headers.Count) { $h.Margin = '2,0,4,10' }
        $script:Headers[$cat] = $h; [void]$script:List.Children.Add($h)
        $grid = New-Object Windows.Controls.Grid; $grid.Margin = '0,0,-10,0'
        1..2 | ForEach-Object { $grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition)) }
        $script:CatGrids[$cat] = $grid; [void]$script:List.Children.Add($grid)
        foreach ($it in $inCat) {
            $card = New-Xaml $CardXaml
            $card.FindName('T').Text = $it.Title
            $shortTxt = if ($it.Appx) {
                'Выключите, чтобы удалить для текущего пользователя'
            } elseif ($it.Short) {
                $s = $it.Short
                if ($s -cmatch '^[А-ЯЁ][а-яё]') { $s = $s.Substring(0, 1).ToLower($script:Ru) + $s.Substring(1) }
                "$(if ($it.Enables) { 'При включении' } else { 'При отключении' }): $s"
            } else { '' }
            $card.FindName('Sh').Text = $shortTxt
            if ($it.Warn) { $w = $card.FindName('W'); $w.Text = "⚠  $($it.Warn)"; $w.Foreground = Brush $WarnColor[$it.Impact]; $w.Visibility = 'Visible' }
            $stripe = $card.FindName('Stripe'); $stripe.Background = Brush $ImpactColor[$it.Impact]; $stripe.ToolTip = $ImpactText[$it.Impact]
            if ($it.Reboot) { $card.FindName('Boot').Visibility = 'Visible' }
            $more = $card.FindName('More'); $more.Style = $script:Styles.Link
            if (-not $it.Desc) {
                $more.Visibility = 'Collapsed'
            } else {
                $more.Tag = $it
                $more.Add_Click({ Show-InfoPopup $this $this.Tag.Title $this.Tag.Desc })
            }
            $cb = $card.FindName('C'); $cb.Style = $script:Styles.Toggle; $cb.Tag = $it
            $cb.Add_Click({ Update-Card $this.Tag; Update-Pending })
            $it.Card = $card; $it.Toggle = $cb; $it.StatusTb = $card.FindName('S')
            Add-Tile2 $grid $card
        }
    }
}
#endregion

#region Per-game Fullscreen Optimizations (FSO)
$script:FsoKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
function Get-FsoGames {
    $out = New-Object System.Collections.Generic.List[object]
    $k = try { Open-Key $script:FsoKey $false $false } catch { $null }
    if (-not $k) { return $out.ToArray() }
    try {
        foreach ($n in $k.GetValueNames()) {
            $raw = "$($k.GetValue($n))"
            if ($raw -match '\bDISABLEDXMAXIMIZEDWINDOWEDMODE\b') {
                $out.Add([pscustomobject]@{ Path = $n; Name = (Split-Path $n -Leaf); Raw = $raw })
            }
        }
    } finally { $k.Close() }
    $out.ToArray()
}
function Set-GameFso([string]$exePath, [bool]$disable) {
    if (-not $exePath) { return }
    $cur = Get-RegRaw $script:FsoKey $exePath
    $tokens = New-Object System.Collections.Generic.List[string]
    if ($cur -and $cur.Value) {
        foreach ($t in ($cur.Value -split '\s+')) {
            if ($t -and $t -ne '~' -and $t -ine 'DISABLEDXMAXIMIZEDWINDOWEDMODE') { $tokens.Add($t) }
        }
    }
    if ($disable) {
        $tokens.Add('DISABLEDXMAXIMIZEDWINDOWEDMODE')
        Set-Reg $script:FsoKey $exePath ('~ ' + ($tokens -join ' ')) 'String'
    } elseif ($tokens.Count) {
        Set-Reg $script:FsoKey $exePath ('~ ' + ($tokens -join ' ')) 'String'
    } else {
        Remove-Reg $script:FsoKey $exePath
    }
}
function Show-FsoOverlay {
    Show-Overlay 'Полноэкранные оптимизации (FSO) для игры' 'Отключение FSO для конкретной игры иногда снижает задержку ввода в полноэкранном режиме, не ломая HDR и Alt+Tab в остальных программах.'
    $games = @(Get-FsoGames)
    if (-not $games.Count) {
        Add-OvText 'Пока не добавлено ни одной игры.' '#8B93A1' 13 '0,4,0,6'
    } else {
        foreach ($g in $games) {
            $card = New-Object Windows.Controls.Border
            $card.CornerRadius = 8; $card.Background = Brush '#171B22'; $card.BorderBrush = Brush '#232831'; $card.BorderThickness = 1; $card.Padding = '12,8'; $card.Margin = '0,0,0,6'
            $row = New-Object Windows.Controls.Grid
            $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '*'
            $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = 'Auto'
            [void]$row.ColumnDefinitions.Add($c1); [void]$row.ColumnDefinitions.Add($c2)
            $sp = New-Object Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
            $nm = New-Object Windows.Controls.TextBlock; $nm.Text = $g.Name; $nm.FontSize = 13; $nm.FontWeight = 'SemiBold'; $nm.Foreground = Brush '#E6E8EB'
            $pt = New-Object Windows.Controls.TextBlock; $pt.Text = $g.Path; $pt.FontSize = 11; $pt.Foreground = Brush '#8B93A1'; $pt.TextTrimming = 'CharacterEllipsis'; $pt.ToolTip = $g.Path
            [void]$sp.Children.Add($nm); [void]$sp.Children.Add($pt)
            $btn = New-AppButton 'Вернуть' $g.Path 'Btn' {
                Set-GameFso $this.Tag $false
                Write-Log "FSO возвращён для: $($this.Tag)"
                Show-FsoOverlay
            }
            $btn.Padding = '10,4'; $btn.FontSize = 11.5; $btn.Margin = '10,0,0,0'
            [Windows.Controls.Grid]::SetColumn($btn, 1)
            [void]$row.Children.Add($sp); [void]$row.Children.Add($btn)
            $card.Child = $row
            [void]$script:OvBody.Children.Add($card)
        }
    }
    Add-OvButton 'Закрыть' { Hide-Overlay } $null
    Add-OvButton 'Выбрать игру (.exe)…' {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'Игры и программы (*.exe)|*.exe'
        if ($dlg.ShowDialog($script:Win)) {
            Set-GameFso $dlg.FileName $true
            Write-Log "FSO отключён для: $($dlg.FileName)"
            Show-FsoOverlay
        }
    } $null 'Primary'
}
#endregion

#region Navigation
function Add-NavItem([string]$tag, [int]$glyph, [string]$label) {
    $g = New-Xaml $NavXaml
    $g.FindName('G').Text = [string][char]$glyph
    $g.FindName('L').Text = $label
    $li = New-Object Windows.Controls.ListBoxItem
    $li.Content = $g; $li.Tag = $tag
    $script:NavItems[$tag] = @{ Badge = $g.FindName('Badge'); BadgeT = $g.FindName('BadgeT') }
    [void]$script:Nav.Items.Add($li)
}
function Add-NavHeader([string]$text) {
    $li = New-Object Windows.Controls.ListBoxItem
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $text; $tb.FontSize = 11; $tb.FontWeight = 'SemiBold'; $tb.Foreground = Brush '#5F6774'; $tb.Margin = '0,8,0,0'
    $li.Content = $tb; $li.IsEnabled = $false; $li.Focusable = $false
    [void]$script:Nav.Items.Add($li)
}
function Select-Nav([string]$tag) {
    foreach ($li in $script:Nav.Items) { if ($li.Tag -eq $tag) { $script:Nav.SelectedItem = $li; $script:Nav.ScrollIntoView($li); return } }
}
function Start-FadeIn($el) {
    # проявление и сдвиг на 8 px снизу, 180 мс; в -Snapshot без анимации, иначе снимок выйдет полупрозрачным
    if ($Snapshot) { return }
    $dur = [Windows.Duration][TimeSpan]::FromMilliseconds(180)
    $ease = New-Object Windows.Media.Animation.QuadraticEase -Property @{ EasingMode = 'EaseOut' }
    $tt = New-Object Windows.Media.TranslateTransform; $el.RenderTransform = $tt
    $el.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation -Property @{ From = 0; To = 1; Duration = $dur; EasingFunction = $ease }))
    $tt.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Object Windows.Media.Animation.DoubleAnimation -Property @{ From = 8; To = 0; Duration = $dur; EasingFunction = $ease }))
}
function Show-View([string]$v) {
    Hide-InfoPopup
    $script:CurView = $v
    $views = @{ home = $script:HomeView; wizard = $script:WizardView; list = $script:ListView; history = $script:HistoryView; clean = $script:CleanView; uninstall = $script:UninstallView; startup = $script:StartupView; drivers = $script:DriversView; apps = $script:AppsView; fixes = $script:FixView }
    foreach ($k in $views.Keys) { $views[$k].Visibility = $(if ($k -eq $v) { 'Visible' } else { 'Collapsed' }) }
    # анимируем только смену раздела или категории: Hide-Overlay снова показывает тот же раздел
    $key = "$v|$(if ($v -eq 'list') { $script:CurCat })"
    if ($key -ne $script:LastShown) { $script:LastShown = $key; Start-FadeIn $views[$v] }
    $script:Footer.Visibility = $(if ($v -eq 'list') { 'Visible' } else { 'Collapsed' })
    switch ($v) {
        'home' { Update-Home } 'history' { Build-History } 'list' { Ensure-ListBuilt; Update-Pending; Update-View }
        'clean' { if (-not $script:CleanBuilt) { Build-Clean } }
        'uninstall' { if (-not $script:UnBuilt) { Invoke-Busy 'Читаю список программ…' { Build-Uninstall } } }
        'startup' { if (-not $script:StartupBuilt) { Invoke-Busy 'Проверяю автозагрузку…' { Build-Startup } } }
        'drivers' { if (-not $script:DrvBuilt) { Build-Drivers } }
        'apps' { if (-not $script:AppsBuilt) { Build-Apps } }
        'fixes' { if (-not $script:FixBuilt) { Build-Fixes } }
    }
    Update-Busy
}
function Invoke-Busy([string]$text, [scriptblock]$work) {
    # вкладка уже видна; надпись по центру отрисовывается до долгой работы, чтобы окно не казалось зависшим
    $script:Loading.Text = $text; $script:Loading.Visibility = 'Visible'; Pump
    try { & $work } finally { $script:Loading.Visibility = 'Collapsed' }
}
#endregion

#region Home and questionnaire
function Get-HomeBottlenecks {
    $issues = New-Object System.Collections.ArrayList
    try {
        $dm = New-Object WT.Disp+DEVMODE
        $dm.dmSize = [int16][Runtime.InteropServices.Marshal]::SizeOf($dm)
        if ([WT.Disp]::EnumDisplaySettings($null, -1, [ref]$dm)) {
            $curW = $dm.dmPelsWidth; $curH = $dm.dmPelsHeight; $curHz = $dm.dmDisplayFrequency; $maxHz = $curHz
            $i = 0
            while ([WT.Disp]::EnumDisplaySettings($null, $i, [ref]$dm)) {
                if ($dm.dmPelsWidth -eq $curW -and $dm.dmPelsHeight -eq $curH -and $dm.dmDisplayFrequency -gt $maxHz) { $maxHz = $dm.dmDisplayFrequency }
                $i++
            }
            if ($curHz -gt 0 -and $curHz -le 60 -and $maxHz -ge 100) {
                [void]$issues.Add(@{ Text = "Монитор работает на $curHz Гц, хотя поддерживает $maxHz Гц — включите максимум в параметрах экрана."; Action = 'display'; Btn = 'Настройки экрана' })
            }
        }
    } catch {}
    try {
        $mem = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        if ($mem.Count) {
            $cfg = [int](($mem | Where-Object { $_.ConfiguredClockSpeed -gt 0 } | Measure-Object ConfiguredClockSpeed -Minimum).Minimum)
            $spd = [int](($mem | Where-Object { $_.Speed -gt 0 } | Measure-Object Speed -Maximum).Maximum)
            $type = [int]$mem[0].SMBIOSMemoryType
            if ($cfg -gt 0 -and (($spd -gt $cfg) -or ($type -eq 26 -and $cfg -le 2400) -or ($type -eq 34 -and $cfg -le 4800))) {
                [void]$issues.Add(@{ Text = "ОЗУ работает на $cfg МГц — возможно, в BIOS не включён профиль XMP/EXPO (потеря до 10–25% FPS)."; Action = $null; Btn = $null })
            }
        }
    } catch {}
    try {
        $dsk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction Stop
        if ($dsk -and $dsk.Size -gt 0) {
            $pct = [int][Math]::Round(100 * ($dsk.Size - $dsk.FreeSpace) / $dsk.Size)
            if ($pct -ge 85) {
                [void]$issues.Add(@{ Text = "Системный диск заполнен на $pct% — при заполнении >85% скорость SSD и отклик Windows падают."; Action = 'clean'; Btn = 'Открыть очистку' })
            }
        }
    } catch {}
    $issues.ToArray()
}
function Update-Home {
    $cfg = @($script:Items | Where-Object { -not $_.Appx })
    $on = @($cfg | Where-Object { $_.State -eq 'on' }).Count
    $script:HomeCount.Text = "$on из $($cfg.Count)"
    $script:HomeBar.Maximum = [Math]::Max(1, $cfg.Count); $script:HomeBar.Value = $on
    $apps = @($script:Items | Where-Object { $_.Appx -and $_.State -ne 'on' }).Count
    $script:HomeApps.Text = "$apps"
    $snaps = @(Get-ChildItem -Path $script:DataDir -Filter 'snapshot-*.json' -ErrorAction SilentlyContinue).Count
    $script:HomeSnaps.Text = "$snaps"
    $n = Get-PlanCount (Get-Answers)
    $script:HomePlan.Text = $(if ($n) { "Без вопросов уже можно улучшить настроек: $n. После ответов, скорее всего, больше." } else { 'Основное уже настроено. Ответы на вопросы помогут донастроить остальное.' })
    try {
        $dsk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction Stop
        $script:HomeDisk.Text = "$(Format-Size $dsk.FreeSpace) из $(Format-Size $dsk.Size)"
        $script:HomeDiskBar.Maximum = [Math]::Max(1, [double]$dsk.Size)
        $script:HomeDiskBar.Value = [double]($dsk.Size - $dsk.FreeSpace)
        $pct = $(if ($dsk.Size -gt 0) { 100 * ($dsk.Size - $dsk.FreeSpace) / $dsk.Size } else { 0 })
        $script:HomeDiskBar.Foreground = Brush $(if ($pct -ge 92) { '#FF7B72' } elseif ($pct -ge 85) { '#F2CC60' } else { '#4F8CFF' })
    } catch { $script:HomeDisk.Text = '—' }
    if ($script:StartupBuilt -and $script:StartupItems) {
        $onSu = @($script:StartupItems | Where-Object { $_.On }).Count
        $script:HomeStartup.Text = "$onSu активных из $($script:StartupItems.Count)"
    }
    if (-not $script:HomeHealthDone -and -not $script:BgJobs['homehealth']) {
        $script:HomeStartup.Text = '…'; $script:HomeGpu.Text = '…'
        $fns = @('Get-StartupItems', 'Get-ApprovedMap', 'Open-Key', 'Get-RegRaw', 'Format-RegVal', 'Resolve-CommandExe', 'Get-AgeMonths', 'Format-Age', 'Get-HomeBottlenecks')
        Start-Bg 'homehealth' $fns @{ RunKeys = $script:RunKeys; StartupFolders = $script:StartupFolders; SuOffExt = $SuOffExt } {
            param($sync)
            $su = @(Get-StartupItems)
            $suOn = @($su | Where-Object { $_.On }).Count
            $gpuTxt = 'не найден'
            try {
                $gpu = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -notmatch 'ROOT\\|SWD\\' } | Select-Object -First 1
                if ($gpu) {
                    $m = Get-AgeMonths $gpu.DriverDate
                    $age = $(if ($null -ne $m) { Format-Age $gpu.DriverDate } else { '' })
                    $gpuTxt = "$($gpu.Name)$(if ($age) { " ($age)" })"
                }
            } catch {}
            $diag = @(Get-HomeBottlenecks)
            @{ SuText = "$suOn активных из $($su.Count)"; GpuText = $gpuTxt; Diag = $diag }
        } $null {
            param($s)
            $script:HomeHealthDone = $true
            if (-not $s.Error -and $s.Result -and $s.Result.Count) {
                $r = $s.Result[0]
                $script:HomeStartup.Text = $r.SuText
                $script:HomeGpu.Text = $r.GpuText
                $script:DiagList.Children.Clear()
                $items = @($r.Diag)
                if ($items.Count) {
                    foreach ($it in $items) {
                        $row = New-Object Windows.Controls.Grid; $row.Margin = '0,2,0,2'
                        $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '*'
                        $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = 'Auto'
                        [void]$row.ColumnDefinitions.Add($c1); [void]$row.ColumnDefinitions.Add($c2)
                        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = "•  $($it.Text)"; $tb.Foreground = Brush '#F2CC60'; $tb.FontSize = 12.5; $tb.TextWrapping = 'Wrap'; $tb.VerticalAlignment = 'Center'
                        [void]$row.Children.Add($tb)
                        if ($it.Btn -and $it.Action) {
                            $b = New-AppButton $it.Btn $it.Action 'Warn' {
                                if ($this.Tag -eq 'display') { Open-Url 'ms-settings:display' }
                                elseif ($this.Tag -eq 'clean') { Select-Nav 'clean' }
                            }
                            $b.Padding = '10,4'; $b.FontSize = 11.5; $b.Margin = '10,0,0,0'
                            [Windows.Controls.Grid]::SetColumn($b, 1)
                            [void]$row.Children.Add($b)
                        }
                        [void]$script:DiagList.Children.Add($row)
                    }
                    $script:DiagBanner.Visibility = 'Visible'
                } else {
                    $script:DiagBanner.Visibility = 'Collapsed'
                }
            } else {
                $script:HomeStartup.Text = '—'; $script:HomeGpu.Text = '—'
            }
        }
    }
    Update-RebootUi
}
function Invoke-Preset([string]$kind) {
    Ensure-ListBuilt
    Reset-Toggles
    $extra = switch ($kind) {
        'game'    { @('gamedvr', 'hags', 'mouse', 'sticky', 'powerplan', 'hiber', 'powerthrottle', 'usbsuspend', 'windowedopt', 'pcieaspm') }
        'privacy' { @('inputpers', 'cloudsearch', 'crossclip', 'lockscreennotif', 'trackprogs', 'edgetel', 'chrometel', 'firefoxtel') }
        'laptop'  { @('edgebg', 'bgapps', 'startupdelay', 'dosvc', 'noautoreboot') }
        default   { @() }
    }
    foreach ($it in $script:Items) {
        if ($it.Appx -or -not $it.Toggle -or -not $it.Toggle.IsEnabled) { continue }
        $safeHit = ($kind -eq 'privacy' -and $it.Cat -eq 'Приватность' -and $it.Impact -eq 'none') -or
                   ($kind -ne 'privacy' -and $it.Impact -eq 'none' -and $it.Auto)
        if ($safeHit -or ($extra -contains $it.Id)) { $it.Toggle.IsChecked = Get-ToggleForApply $it $true }
    }
    Update-Pending
    Show-Review
}
function Invoke-ResetToWindows {
    Ensure-ListBuilt
    $cnt = 0
    foreach ($it in $script:Items) {
        if ($it.Appx -or -not $it.Toggle) { continue }
        $it.Toggle.IsChecked = Get-ToggleForApply $it $false
        if (Test-Pending $it) { $cnt++ }
    }
    Update-Pending
    if ($cnt -eq 0) {
        Show-Overlay 'Сброс к Windows' 'Все настройки OknoTune уже находятся в состоянии Windows по умолчанию.'
        Add-OvButton 'Понятно' { Hide-Overlay } $null 'Primary'
    } else {
        Show-Review
    }
}
function Update-WizCount {
    $n = Get-PlanCount $script:Answers
    $script:WizCount.Text = $(if ($n) { "С такими ответами изменится настроек: $n" } else { 'С такими ответами менять нечего: всё уже как надо' })
}
function Start-Wizard {
    $script:Answers = Get-Answers
    $script:WizList.Children.Clear(); $script:QRadios = @{}; $script:Touched = @{}
    $lastSection = $null
    foreach ($q in $script:Questions) {
        if (-not (Test-Question $q)) { continue }
        if ($q.Section -ne $lastSection) {
            $h = New-Object Windows.Controls.TextBlock
            $h.Text = $q.Section.ToUpper(); $h.FontSize = 11; $h.FontWeight = 'SemiBold'; $h.Foreground = Brush '#6B7380'
            $h.Margin = $(if ($lastSection) { '2,16,0,8' } else { '2,4,0,8' })
            [void]$script:WizList.Children.Add($h); $lastSection = $q.Section
        }
        $row = New-Xaml $QuestionXaml
        $row.FindName('Q').Text = $q.Text
        $row.FindName('H').Text = $q.Hint
        if ($q.Detect -and $script:Detected[$q.Detect]) { $row.FindName('A').Visibility = 'Visible' }
        $pairRb = @{}
        foreach ($pair in @(@('Y', 'yes'), @('N', 'no'))) {
            $rb = $row.FindName($pair[0])
            $rb.Style = $script:Styles.Seg; $rb.GroupName = "q_$($q.Id)"; $rb.Tag = @{ Q = $q.Id; V = $pair[1] }
            $rb.IsChecked = $script:Answers[$q.Id] -eq $pair[1]
            $rb.Add_Checked({
                $script:Answers[$this.Tag.Q] = $this.Tag.V; $script:Touched[$this.Tag.Q] = $true
                $sets = $script:QById[$this.Tag.Q].Sets
                if ($this.Tag.V -eq 'yes' -and $sets) {
                    foreach ($k in $sets.Keys) {
                        if ($script:QRadios.ContainsKey($k)) { $script:QRadios[$k][$sets[$k]].IsChecked = $true } else { $script:Answers[$k] = $sets[$k] }
                    }
                }
                Update-WizCount
            })
            $pairRb[$pair[1]] = $rb
        }
        $script:QRadios[$q.Id] = $pairRb
        [void]$script:WizList.Children.Add($row)
    }
    Update-WizCount
    $script:NavBusy = $true; $script:Nav.SelectedIndex = -1; $script:NavBusy = $false
    Show-View 'wizard'
}
function Complete-Wizard {
    Ensure-ListBuilt
    $want = Get-PlanWant $script:Answers
    foreach ($it in $script:Items) {
        if (-not $it.Toggle.IsEnabled) { continue }
        if ($want.ContainsKey($it.Id)) { $it.Toggle.IsChecked = Get-ToggleForApply $it $want[$it.Id] }
        else { $it.Toggle.IsChecked = Get-ToggleForApply $it ($it.State -eq 'on') }
    }
    Update-Pending
    Show-Review
}
#endregion

#region Review, apply, result
function Show-Review {
    $changes = @($script:Items | Where-Object { Test-Pending $_ })
    if (-not $changes.Count) {
        Show-Overlay 'Нечего применять' 'Выбранные настройки уже совпадают с тем, что есть в системе.'
        Add-OvButton 'Понятно' { Hide-Overlay } $null 'Primary'
        return
    }
    $script:ReviewChanges = $changes
    $reboot = @($changes | Where-Object { $_.Reboot }).Count
    Show-Overlay 'Что изменится' "Изменений: $($changes.Count). Перед применением сохранится снимок для отката."
    foreach ($c in $Cats.Keys) {
        $inCat = @($changes | Where-Object { $_.Cat -eq $c })
        if (-not $inCat.Count) { continue }
        Add-OvText $c.ToUpper() '#6B7380' 11 '0,8,0,6' -Bold
        foreach ($it in $inCat) {
            $wantApply = Get-WantApply $it
            $dot = $(if ($wantApply) { $ImpactColor[$it.Impact] } else { '#6B7380' })
            # для применяемых — действие и что получится (Short с карточки), чтобы не понять наоборот
            $tail = $(if ($wantApply -and -not $it.Appx -and $it.Short) { "$(Get-Verb $it) — $($it.Short)" } else { Get-Verb $it })
            Add-OvLine $it.Title "  —  $tail" $dot
        }
    }
    $on = @($changes | Where-Object { (Get-WantApply $_) -and $_.Warn -and -not $_.Appx })
    $breaks = @($on | Where-Object { $_.Impact -eq 'breaks' } | ForEach-Object { $_.Warn })
    $minor = @($on | Where-Object { $_.Impact -eq 'minor' } | ForEach-Object { $_.Warn })
    if ($breaks.Count) { Add-OvBox 'Перестанет работать' $breaks '#2A1414' '#6B2A2A' '#FF9B94' }
    if ($minor.Count) { Add-OvBox 'Может измениться' $minor '#2A2311' '#6B5418' '#F2CC60' }
    $apps = @($changes | Where-Object { $_.Appx } | ForEach-Object { $_.Title })
    if ($apps.Count) { Add-OvBox 'Будут удалены приложения (вернуть можно из Microsoft Store)' $apps '#1F1830' '#4B3A78' '#C4A5FF' }
    if ($reboot) { Add-OvText "После применения понадобится перезагрузка: настроек с перезагрузкой $reboot." '#9DB4FF' 13 '0,10,0,0' }

    $script:OvRestore = New-Object Windows.Controls.CheckBox
    $script:OvRestore.Style = $script:Styles.Toggle; $script:OvRestore.IsChecked = $true; $script:OvRestore.VerticalAlignment = 'Center'
    $lbl = New-Object Windows.Controls.TextBlock; $lbl.Text = 'Точка восстановления'; $lbl.Foreground = Brush '#AEB4BF'; $lbl.FontSize = 12; $lbl.Margin = '8,0,0,0'; $lbl.VerticalAlignment = 'Center'
    [void]$script:OvLeft.Children.Add($script:OvRestore); [void]$script:OvLeft.Children.Add($lbl)
    if ($script:CurView -ne 'list') { Add-OvButton 'Настроить вручную' { $script:Overlay.Visibility = 'Collapsed'; Select-Nav 'Все' } $null }
    Add-OvButton 'Назад' { Hide-Overlay } $null
    Add-OvButton 'Применить' { Invoke-Changes $script:ReviewChanges ([bool]$script:OvRestore.IsChecked) } $null 'Primary'
}
# Возвращает текст ошибки или $null
function New-RestorePoint([string]$desc) {
    Write-Log 'Создаю точку восстановления…'; Pump
    # Windows создаёт максимум одну точку за 24 часа; frequency=0 снимает лимит на время вызова
    $srKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $freqPrev = Get-RegRaw $srKey 'SystemRestorePointCreationFrequency'
    $freqChanged = (-not $freqPrev) -or ($freqPrev.Value -ne '0')
    if ($freqChanged) { try { Set-Reg $srKey 'SystemRestorePointCreationFrequency' 0 'DWord' } catch { $freqChanged = $false } }
    $w = $null; $err = $null
    try { Checkpoint-Computer -Description $desc -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningVariable w -WarningAction SilentlyContinue }
    catch { $err = $_.Exception.Message }
    finally {
        if ($freqChanged) {
            try {
                if ($freqPrev) { Set-Reg $srKey 'SystemRestorePointCreationFrequency' $freqPrev.Value $freqPrev.Kind }
                else { Remove-Reg $srKey 'SystemRestorePointCreationFrequency' }
            } catch {}
        }
    }
    if ($w) { $err = "$w" }
    $err
}
function Confirm-HomeRestore {
    Show-Overlay 'Создать точку восстановления?' 'Windows сохранит текущее состояние системы. К нему можно будет вернуться через «Восстановление системы» (rstrui).'
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Создать' { Invoke-HomeRestore } $null 'Primary'
}
function Invoke-HomeRestore {
    Show-Overlay 'Создаю точку восстановления' 'Обычно это занимает до минуты'
    $script:OvProgress.Visibility = 'Visible'; $script:OvProgress.IsIndeterminate = $true; Pump
    $err = New-RestorePoint 'OknoTune: вручную'
    $script:OvProgress.IsIndeterminate = $false
    if ($err) { Write-Log "Точка восстановления не создана: $err"; Show-Overlay 'Не получилось' "Точка восстановления не создана: $err"; Add-OvText 'Проверьте, что защита системы включена для диска C: (Панель управления → Восстановление → Настройка восстановления системы).' }
    else { Write-Log 'Точка восстановления создана'; Show-Overlay 'Готово' 'Точка восстановления создана. Откатиться к ней можно через «Восстановление системы» (rstrui).' }
    Add-OvButton 'Готово' { Hide-Overlay } $null 'Primary'
}
function Invoke-Changes($changes, [bool]$restore) {
    Show-Overlay 'Применяю изменения' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    if ($restore) {
        $err = New-RestorePoint 'OknoTune'
        if ($err -and [Windows.MessageBox]::Show($script:Win, "Точка восстановления не создана:`n$err`n`nПродолжить без неё? Снимок для отката всё равно сохранится.", 'OknoTune', 'YesNo', 'Warning') -ne 'Yes') {
            Write-Log 'Отменено'; Hide-Overlay; return
        }
    }
    Update-TaskCache
    $snap = @($changes | ForEach-Object { Get-Snapshot $_ (Get-WantApply $_) })
    $file = Join-Path $script:DataDir ('snapshot-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
    ConvertTo-Json -InputObject $snap -Depth 6 | Set-Content -Path $file -Encoding UTF8
    $ok = @(); $bad = @(); $reboot = $false; $i = 0
    foreach ($it in $changes) {
        $i++; $en = Get-WantApply $it
        $script:OvProgress.Value = 100 * $i / $changes.Count
        Write-Log ('{0}: {1}' -f $(if ($en) { if ($it.Appx) { 'Удаляю' } elseif ($it.Enables) { 'Включаю' } else { 'Отключаю' } } else { 'Возвращаю' }), $it.Title); Pump
        try { Set-TweakState $it $en; $ok += "$($it.Title)  —  $(Get-Verb $it -Done)"; if ($it.Reboot) { $reboot = $true } }
        catch { $bad += "$($it.Title): $($_.Exception.Message)"; Write-Log "Ошибка «$($it.Title)»: $($_.Exception.Message)" }
    }
    Write-Log 'Проверяю результат…'; Pump
    Update-Caches; Update-States; Reset-Toggles; Update-Pending
    if ($reboot) { Set-RebootPending }
    Write-Log "Готово: изменено $($ok.Count), ошибок $($bad.Count)"
    Show-Result $(if ($bad.Count) { 'Готово, но есть ошибки' } else { 'Готово' }) $ok $bad $reboot
}
function Show-Result([string]$title, $ok, $bad, [bool]$reboot) {
    Show-Overlay $title "Изменено: $(@($ok).Count)  ·  ошибок: $(@($bad).Count)"
    foreach ($l in $ok) { Add-OvText "✓  $l" '#7EE2A0' 13 '0,0,0,5' }
    if (@($bad).Count) { Add-OvBox 'Не получилось' $bad '#2A1414' '#6B2A2A' '#FF9B94' }
    if ($reboot) {
        Add-OvBox 'Нужна перезагрузка' @('Часть изменений заработает только после перезагрузки компьютера.') '#2A2311' '#6B5418' '#F2CC60'
        Add-OvButton 'Позже' { Hide-Overlay } $null
        Add-OvButton 'Перезагрузить сейчас' { Invoke-Reboot } $null 'Primary'
    } else {
        Add-OvButton 'Готово' { Hide-Overlay } $null 'Primary'
    }
}
#endregion

#region History
function Get-SnapTitle($e) { if ($e.Title) { $e.Title } elseif ($script:ItemsById[$e.Id]) { $script:ItemsById[$e.Id].Title } else { $e.Id } }
function Read-Snap([string]$path) { $x = ConvertFrom-Json (Get-Content -Path $path -Raw -Encoding UTF8); $x }   # PS 5.1 returns the array as one object; emitting $x unrolls it
function Get-SnapDate($f) {
    $m = [regex]::Match($f.Name, '\d{8}-\d{6}')
    if ($m.Success) { [datetime]::ParseExact($m.Value, 'yyyyMMdd-HHmmss', $null) } else { $f.LastWriteTime }
}
function Get-HistFiles { @(Get-ChildItem -Path $script:DataDir -Filter '*.json' -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(snapshot|restored)-' } | Sort-Object { Get-SnapDate $_ } -Descending) }
function Invoke-HistoryPrune([int]$Days = 180) {
    $cut = (Get-Date).AddDays(-$Days)
    $old = @(Get-HistFiles | Where-Object { (Get-SnapDate $_) -lt $cut })
    foreach ($f in $old) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    if ($old.Count) { Write-Log "История: удалено снимков старше $Days дней: $($old.Count)" }
}
function Confirm-HistoryClear {
    $files = Get-HistFiles
    if (-not $files.Count) { return }
    $bytes = [long]0; foreach ($f in $files) { $bytes += $f.Length }
    Show-Overlay 'Очистить историю?' "Будет удалено файлов: $($files.Count) ($(Format-Size $bytes)). После этого откатить эти применения будет нельзя."
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Удалить историю' { Invoke-HistoryClear } $null 'Warn'
}
function Invoke-HistoryClear {
    $files = Get-HistFiles
    Show-Overlay 'Чищу историю' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; $i = 0
    foreach ($f in $files) {
        $i++; $script:OvProgress.Value = 100 * $i / $files.Count
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue; Pump
    }
    Write-Log "История: очищено снимков: $($files.Count)"
    $script:OvProgress.Visibility = 'Collapsed'
    Show-Overlay 'Готово' "Удалено файлов: $($files.Count)."
    Add-OvButton 'Готово' { Hide-Overlay; Build-History } $null 'Primary'
}
function Build-History {
    $script:HistList.Children.Clear()
    $files = Get-HistFiles
    $active = @($files | Where-Object { $_.Name -like 'snapshot-*' }).Count
    $script:HistSub.Text = $(if ($files.Count) { "Каждое применение сохраняется здесь. Откат возвращает значения, которые были до него. Можно откатить: $active." } else { 'Пока ничего не применялось.' })
    foreach ($f in $files) {
        $entries = @(Read-Snap $f.FullName)
        $card = New-Xaml $HistXaml
        $card.FindName('T').Text = (Get-SnapDate $f).ToString('d MMMM yyyy, HH:mm', $script:Ru)
        $restored = $f.Name -like 'restored-*'
        $card.FindName('S').Text = "Изменений: $($entries.Count)" + $(if ($restored) { '  ·  уже откачено' } else { '' })
        $titles = @($entries | ForEach-Object { Get-SnapTitle $_ })
        $card.FindName('L').Text = (($titles | Select-Object -First 8) -join ', ') + $(if ($titles.Count -gt 8) { " и ещё $($titles.Count - 8)" } else { '' })
        $b = $card.FindName('B'); $b.Style = $script:Styles.Btn; $b.Tag = $f.FullName
        if ($restored) { $b.IsEnabled = $false; $card.Opacity = 0.6 }
        $b.Add_Click({ Confirm-Undo $this.Tag })
        [void]$script:HistList.Children.Add($card)
    }
}
function Confirm-Undo([string]$path) {
    $f = Get-Item $path
    $entries = @(Read-Snap $path)
    Show-Overlay 'Откатить изменения?' "От $((Get-SnapDate $f).ToString('d MMMM, HH:mm', $script:Ru)). Эти настройки вернутся к значениям, которые были до применения:"
    foreach ($e in $entries) {
        $note = $(if ($e.Id -like 'app:*') {
            $pk = @($e.Appx | Where-Object { $_ })
            $(if ($pk.Count) { "  —  приложение не вернётся, ставьте из Store (пакет: $($pk[0]))" } else { '  —  приложение не вернётся, ставьте из Store' })
        } elseif ($e.Id -like 'startup:*') { '  —  автозагрузка вернётся, как было' }
        elseif ($e.Id -like 'clean:reg*') { '  —  удалённые записи реестра восстановятся из .reg-бэкапа' }
        elseif ($e.Id -eq 'fix:dns') { '  —  вернётся прежний DNS' }
        elseif ($e.Id -like 'fix:*') { '  —  службы снова будут отключены' } else { '' })
        Add-OvLine (Get-SnapTitle $e) $note '#6B7380'
    }
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Откатить' { param($p) Invoke-Undo $p } $path 'Primary'
}
function Invoke-Undo([string]$path) {
    Show-Overlay 'Откатываю' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    $entries = @(Read-Snap $path)
    $ok = @(); $bad = @(); $reboot = $false; $i = 0
    foreach ($e in $entries) {
        $i++; $script:OvProgress.Value = 100 * $i / $entries.Count
        $t = Get-SnapTitle $e
        Write-Log "Откат: $t"; Pump
        if ($e.Id -like 'app:*') { continue }
        try { Restore-Entry $e; $ok += "$t  —  как было"; if ($script:ItemsById[$e.Id].Reboot) { $reboot = $true } }
        catch { $bad += "${t}: $($_.Exception.Message)" }
    }
    $f = Get-Item $path
    Rename-Item -Path $path -NewName ($f.Name -replace '^snapshot-', 'restored-')
    if (@($entries | Where-Object { $_.Id -like 'startup:*' }).Count) { $script:StartupBuilt = $false }
    if (@($entries | Where-Object { $_.Id -eq 'fix:dns' }).Count -and $script:FixBuilt -and $script:DnsLabel) { $script:DnsLabel.Text = Get-DnsLabel }
    Update-Caches; Update-States; Reset-Toggles; Update-Pending
    if ($reboot) { Set-RebootPending }
    Write-Log "Откат: восстановлено $($ok.Count), ошибок $($bad.Count)"
    Show-Result $(if ($bad.Count) { 'Откат выполнен с ошибками' } else { 'Откат выполнен' }) $ok $bad $reboot
}
#endregion

#region Profile: selected settings to/from a file
function Export-Profile {
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'Профиль OknoTune (*.json)|*.json'; $dlg.FileName = 'oknotune-profile.json'
    if (-not $dlg.ShowDialog($script:Win)) { return }
    Ensure-ListBuilt
    $sel = [ordered]@{}
    foreach ($it in $script:Items) { if ($it.Toggle) { $sel[$it.Id] = Get-WantApply $it } }
    ConvertTo-Json -InputObject ([ordered]@{ App = 'OknoTune'; Version = 1; Items = $sel }) -Depth 4 | Set-Content -Path $dlg.FileName -Encoding UTF8
    Write-Log "Профиль сохранён: $($dlg.FileName) (настроек: $($sel.Count))"
}
function Import-Profile {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Профиль OknoTune (*.json)|*.json'
    if (-not $dlg.ShowDialog($script:Win)) { return }
    try { $p = ConvertFrom-Json (Get-Content -Path $dlg.FileName -Raw -Encoding UTF8) } catch { $p = $null }
    if (-not $p -or $p.App -ne 'OknoTune' -or -not $p.Items) { [void][Windows.MessageBox]::Show($script:Win, 'Это не файл профиля OknoTune.', 'OknoTune'); return }
    Ensure-ListBuilt
    $n = 0
    foreach ($pr in $p.Items.PSObject.Properties) {
        $it = $script:ItemsById[$pr.Name]
        if ($it -and $it.Toggle -and $it.Toggle.IsEnabled) { $it.Toggle.IsChecked = Get-ToggleForApply $it ([bool]$pr.Value); $n++ }
    }
    Update-Pending; Update-View
    Write-Log "Профиль загружен: загружено настроек $n. Проверьте и нажмите «Проверить и применить»"
}
#endregion

#region Feedback: Google Form, заполненная заранее; отправляет сам пользователь
$FeedbackForm = 'https://docs.google.com/forms/d/e/1FAIpQLSccuidwtiVW_wYU4d-Fho5KH2bjUJKghmrY3M7iF6exg0-YpQ/viewform'
$FeedbackFields = @{ Section = 'entry.1250054791'; Version = 'entry.1466109807'; Windows = 'entry.859605807'; Log = 'entry.1585251946' }
function Get-AnonLog([int]$lines = 300) {
    # журнал без имени пользователя и компьютера
    if (-not (Test-Path $script:LogFile)) { return '' }
    $t = @(Get-Content -Path $script:LogFile -Tail $lines -Encoding UTF8) -join "`n"
    if ($env:USERPROFILE) { $t = $t -replace [regex]::Escape($env:USERPROFILE), '%USERPROFILE%' }
    if ($env:USERNAME) { $t = $t -replace "(?i)(?<!\w)$([regex]::Escape($env:USERNAME))(?!\w)", '<user>' }
    if ($env:COMPUTERNAME) { $t = $t -replace "(?i)(?<!\w)$([regex]::Escape($env:COMPUTERNAME))(?!\w)", '<pc>' }
    $t
}
function Get-WinLabel {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    "$((Get-CimInstance Win32_OperatingSystem).Caption) $($cv.DisplayVersion) (сборка $($cv.CurrentBuild).$($cv.UBR))".Trim()
}
function Get-ReportUrl([string]$log) {
    # раздел — по текущей вкладке; значения должны совпадать с пунктами списка в форме
    $section = switch ($script:CurView) { { $_ -in 'home', 'wizard' } { 'Главное окно' } 'list' { 'Настройки' }
        { $_ -in 'clean', 'uninstall', 'startup', 'drivers', 'fixes', 'apps' } { 'Инструменты' } default { 'Другое' } }
    $q = "usp=pp_url&$($FeedbackFields.Section)=$([Uri]::EscapeDataString($section))&$($FeedbackFields.Version)=$([Uri]::EscapeDataString($script:Version))&$($FeedbackFields.Windows)=$([Uri]::EscapeDataString((Get-WinLabel)))"
    # в ссылку — только конец журнала: длину адреса ограничивает браузер; полный журнал уходит в буфер обмена
    $tail = @($log -split "`n"); $take = $tail.Count
    while ($take -gt 0 -and [Uri]::EscapeDataString(($tail[-$take..-1] -join "`n")).Length -gt 4000) { $take-- }
    if ($take -gt 0) { $q += "&$($FeedbackFields.Log)=$([Uri]::EscapeDataString(($tail[-$take..-1] -join "`n")))" }
    "$FeedbackForm`?$q"
}
function Confirm-Report {
    Show-Overlay 'Сообщить о проблеме' 'Откроется Google Форма. Входить в Google не нужно, отправляете вы сами.'
    Add-OvLine 'Уже заполнено' '  — версия OknoTune, Windows, раздел программы и последние строки журнала.' '#4F8CFF'
    Add-OvLine 'Журнал целиком скопируется в буфер обмена' '  — если в форме не все строки, вставьте его в поле «Журнал» (Ctrl+V).' '#D29922'
    Add-OvLine 'Имя пользователя и компьютера' '  — в журнале заменены на <user> и <pc>.' '#3FB950'
    Add-OvLine 'Не пишите личные данные' '  — имя, телефон, почту, адрес. Ответ на заявку будет в описании нового релиза.' '#F85149'
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Открыть форму' { Open-Report } $null 'Primary'
}
function Open-Report {
    $log = Get-AnonLog
    try { if ($log) { [Windows.Clipboard]::SetText($log) } } catch {}
    Open-Url (Get-ReportUrl $log)
    Write-Log 'Открыта форма обратной связи'
    Hide-Overlay
}
#endregion
