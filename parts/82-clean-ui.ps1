#region Cleanup UI
$CleanXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" CornerRadius="8" Margin="0,0,8,6" Background="#171B22" BorderBrush="#232831" BorderThickness="1">
 <Grid>
  <Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Name="Stripe" CornerRadius="7,0,0,7"/>
  <StackPanel Grid.Column="1" Margin="10,7,6,7" VerticalAlignment="Center">
   <WrapPanel>
    <TextBlock Name="T" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" VerticalAlignment="Center"/>
    <TextBlock Name="WarnIcon" Text="⚠" FontSize="11" Margin="6,0,0,0" VerticalAlignment="Center" Visibility="Collapsed"/>
    <Button Name="More" Content="Подробнее ▾" Margin="8,0,0,0" VerticalAlignment="Center"/>
   </WrapPanel>
   <StackPanel Name="Details" Margin="0,4,0,0" Visibility="Collapsed">
    <TextBlock Name="D" TextWrapping="Wrap" Foreground="#8B93A1" FontSize="11"/>
    <TextBlock Name="W" TextWrapping="Wrap" FontSize="11" Margin="0,3,0,0" Visibility="Collapsed"/>
   </StackPanel>
  </StackPanel>
  <TextBlock Name="Sz" Grid.Column="2" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" VerticalAlignment="Center" Margin="8,0,8,0" MinWidth="60" TextAlignment="Right"/>
  <CheckBox Name="C" Grid.Column="3" VerticalAlignment="Center" Margin="4,0,10,0"/>
 </Grid>
</Border>
'@
function Update-CleanTotal {
    $sum = [long]0
    foreach ($c in $script:CleanItems) { if ($c.Toggle.IsChecked -and $c.Bytes) { $sum += $c.Bytes } }
    $script:CleanTotal.Text = Format-Size $sum
    $script:CleanDisk.Text = "Свободно на диске $($env:SystemDrive) $(Format-Size (Get-FreeBytes))"
    $script:BtnClean.IsEnabled = @($script:CleanItems | Where-Object { $_.Toggle.IsChecked }).Count -gt 0
}
function Set-CleanSize($c, $bytes) {
    $c.Bytes = $bytes
    $c.SizeTb.Text = Format-Size $bytes
    $c.SizeTb.Foreground = Brush $(if ($bytes -gt 100MB) { '#E6E8EB' } else { '#8B93A1' })
}
function Update-CleanSizes {
    # обход папок идёт в фоне, размеры появляются по мере подсчёта
    if ($script:BgJobs['clean']) { return }
    Build-LeftoverClean
    Build-DevClean
    $script:BtnRescan.IsEnabled = $false; $script:BtnClean.IsEnabled = $false
    foreach ($c in $script:CleanItems) { $c.SizeTb.Text = '…'; $c.Bytes = $null }
    # пункты со своей функцией размера (корзина через COM, WinSxS) быстрые — считаем здесь
    foreach ($c in @($script:CleanItems | Where-Object { $_.Size })) { Set-CleanSize $c (Get-CleanSize $c) }
    $jobs = @($script:CleanItems | Where-Object { -not $_.Size } | ForEach-Object { @{ Id = $_.Id; Title = $_.Title; MinAge = $_.MinAge; Paths = $_.Paths.ToString() } })
    $script:CleanJobCount = $jobs.Count
    $script:CleanTotal.Text = '…'; $script:CleanDisk.Text = "Свободно на диске $($env:SystemDrive) $(Format-Size (Get-FreeBytes))"
    $script:CleanStatus.Text = "Считаю размер… 0 из $($jobs.Count)"
    $script:CleanBar.Value = 0; $script:CleanBar.Visibility = 'Visible'
    Start-Bg 'clean' @('Test-SafePath', 'Get-FilesSafe', 'Get-CleanFiles', 'Get-CleanSize') @{ CleanRoots = $script:CleanRoots; Lad = $Lad; CleanJobs = $jobs } {
        param($sync)
        $i = 0
        foreach ($c in $CleanJobs) {
            $sync.Text = $c.Title
            $c.Paths = [scriptblock]::Create($c.Paths)
            $sync.Partial[$c.Id] = Get-CleanSize $c
            $i++; $sync.Value = 100 * $i / $CleanJobs.Count
        }
    } {
        param($s)
        foreach ($id in @($s.Partial.Keys)) {
            $c = $script:CleanItems | Where-Object { $_.Id -eq $id }
            if ($c -and $null -eq $c.Bytes) { Set-CleanSize $c $s.Partial[$id] }
        }
        $script:CleanBar.Value = $s.Value
        $script:CleanStatus.Text = "Считаю размер… $($s.Partial.Count) из $($script:CleanJobCount)$(if ($s.Text) { ": $($s.Text)" })"
    } {
        param($s)
        $script:CleanBar.Visibility = 'Collapsed'; $script:BtnRescan.IsEnabled = $true
        foreach ($c in $script:CleanItems) { if ($null -eq $c.Bytes -and $s.Partial.ContainsKey($c.Id)) { Set-CleanSize $c $s.Partial[$c.Id] } elseif ($null -eq $c.Bytes -and -not $c.Size) { $c.SizeTb.Text = '—' } }
        $script:CleanStatus.Text = $(if ($s.Error) { "Не всё удалось посчитать: $($s.Error)" } else { 'Отметьте, что удалить, и нажмите «Очистить».' })
        Update-CleanTotal
    }
}
function Build-Clean {
    $script:CleanList.Children.Clear()
    foreach ($c in $script:CleanItems) {
        $card = New-Xaml $CleanXaml
        $card.FindName('T').Text = $c.Title
        $card.FindName('D').Text = $c.Desc
        $more = $card.FindName('More'); $more.Style = $script:Styles.Link; $more.FontSize = 10.5
        $more.Tag = $card.FindName('Details')
        $more.Add_Click({
            $det = $this.Tag
            $open = $det.Visibility -ne 'Visible'
            $det.Visibility = $(if ($open) { 'Visible' } else { 'Collapsed' })
            $this.Content = $(if ($open) { 'Свернуть ▴' } else { 'Подробнее ▾' })
        })
        if ($c.Warn) {
            $w = $card.FindName('W'); $w.Text = "⚠  $($c.Warn)"; $w.Foreground = Brush $WarnColor[$c.Impact]; $w.Visibility = 'Visible'
            $wi = $card.FindName('WarnIcon'); $wi.Foreground = Brush $WarnColor[$c.Impact]; $wi.ToolTip = $c.Warn; $wi.Visibility = 'Visible'
        }
        $card.FindName('Stripe').Background = Brush $ImpactColor[$c.Impact]
        $cb = $card.FindName('C'); $cb.Style = $script:Styles.Toggle; $cb.IsChecked = $c.Default
        $cb.Add_Click({ Update-CleanTotal })
        $c.Toggle = $cb; $c.SizeTb = $card.FindName('Sz')
        Add-Tile2 $script:CleanList $card
    }
    $script:CleanBuilt = $true
    Update-CleanSizes
}
function Confirm-Clean {
    $sel = @($script:CleanItems | Where-Object { $_.Toggle.IsChecked })
    if (-not $sel.Count) { return }
    $sum = [long]0; foreach ($c in $sel) { if ($c.Bytes) { $sum += $c.Bytes } }
    Show-Overlay 'Очистить выбранное?' "Будет удалено примерно $(Format-Size $sum). Удалённые файлы не восстановить."
    foreach ($c in $sel) { Add-OvLine $c.Title "  —  $(Format-Size $c.Bytes)" $ImpactColor[$c.Impact] }
    $warns = @($sel | Where-Object { $_.Warn } | ForEach-Object { $_.Warn })
    if ($warns.Count) { Add-OvBox 'Обратите внимание' $warns '#2A2311' '#6B5418' '#F2CC60' }
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Очистить' { Invoke-CleanRun } $null 'Primary'
}
function Invoke-CleanRun {
    $sel = @($script:CleanItems | Where-Object { $_.Toggle.IsChecked })
    Show-Overlay 'Очищаю' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    $startFree = Get-FreeBytes; $ok = @(); $i = 0
    foreach ($c in $sel) {
        $i++; $script:OvProgress.Value = 100 * $i / $sel.Count
        Write-Log "Очистка: $($c.Title)"; $script:OvSub.Text = "Очистка: $($c.Title)"; Pump
        $before = Get-FreeBytes
        try { Invoke-Clean $c } catch { Write-Log "Ошибка очистки «$($c.Title)»: $($_.Exception.Message)" }
        $freed = [Math]::Max(0, (Get-FreeBytes) - $before)
        $ok += "$($c.Title)  —  $(Format-Size $freed)"
    }
    $total = [Math]::Max(0, (Get-FreeBytes) - $startFree)
    Write-Log "Очистка завершена, освобождено $(Format-Size $total)"
    Show-Overlay 'Готово' "Освобождено: $(Format-Size $total). Занятые программами файлы пропущены."
    foreach ($l in $ok) { Add-OvText "✓  $l" '#7EE2A0' 13 '0,0,0,5' }
    Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Update-CleanSizes } $null 'Primary'
}
$CleanActionXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" CornerRadius="8" Margin="0,0,8,6" Background="#171B22" BorderBrush="#232831" BorderThickness="1">
 <Grid>
  <Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Name="Stripe" CornerRadius="7,0,0,7"/>
  <StackPanel Grid.Column="1" Margin="10,7,6,7" VerticalAlignment="Center">
   <WrapPanel>
    <TextBlock Name="K" FontSize="10" FontWeight="SemiBold" Foreground="#6B7380" VerticalAlignment="Center"/>
    <Button Name="More" Content="Подробнее ▾" Margin="8,0,0,0" VerticalAlignment="Center"/>
   </WrapPanel>
   <TextBlock Name="T" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" TextWrapping="Wrap" Margin="0,1,0,0"/>
   <TextBlock Name="D" FontSize="11" Foreground="#8B93A1" TextWrapping="Wrap" Margin="0,4,0,0" Visibility="Collapsed"/>
  </StackPanel>
  <StackPanel Name="Btns" Grid.Column="2" VerticalAlignment="Center" Margin="4,7,10,7"/>
 </Grid>
</Border>
'@
function New-CleanActionCard($d, [scriptblock]$onClick) {
    $card = New-Xaml $CleanActionXaml
    $card.FindName('K').Text = $d.Kind.ToUpper(); $card.FindName('T').Text = $d.Title
    $dTb = $card.FindName('D'); $dTb.Text = $d.Details
    $more = $card.FindName('More'); $more.Style = $script:Styles.Link; $more.FontSize = 10.5
    if (-not $d.Details) { $more.Visibility = 'Collapsed' }
    $more.Tag = $dTb
    $more.Add_Click({
        $tb = $this.Tag
        $open = $tb.Visibility -ne 'Visible'
        $tb.Visibility = $(if ($open) { 'Visible' } else { 'Collapsed' })
        $this.Content = $(if ($open) { 'Свернуть ▴' } else { 'Подробнее ▾' })
    })
    $card.FindName('Stripe').Background = Brush $(if ($d.Items.Count) { '#D29922' } else { '#3FB950' })
    if ($d.Items.Count) {
        $btn = New-AppButton 'Выбрать' $d 'Primary' $onClick
        $btn.Padding = '10,4'; $btn.FontSize = 11.5; $btn.Margin = '0'
        [void]$card.FindName('Btns').Children.Add($btn)
    }
    $card
}
# Карточки устройств и драйверов под файлами; скан в фоне
function Build-DevClean {
    if ($script:BgJobs['devclean']) { return }
    $script:DevList.Children.Clear(); $script:DevList.RowDefinitions.Clear()
    Start-Bg 'devclean' @('Get-DevCleanCards', 'Get-GhostDevices', 'Get-StaleDrivers') @{} { param($sync) Get-DevCleanCards $sync } $null {
        param($s)
        if ($s.Error) { Write-Log "Устройства и драйверы: $($s.Error)"; return }
        foreach ($d in @($s.Result)) { Add-Tile2 $script:DevList (New-CleanActionCard $d { Show-DrvCleanup $this.Tag }) }
    }
}
# Окно выбора элементов в виде современных карточек (устройства, драйверы, остатки, реестр)
$PickBarXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,4,0,8">
 <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
 <Grid>
  <TextBox Name="Q" VerticalContentAlignment="Center"/>
  <TextBlock Text="&#xE721;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" Foreground="#6B7380" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
  <TextBlock Name="QH" Text="Поиск по списку…" FontSize="13" Foreground="#6B7380" Margin="33,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
 </Grid>
 <StackPanel Grid.Column="1" Orientation="Horizontal" Margin="10,0,0,0">
  <Button Name="SelAll" Content="Выбрать все" Margin="0,0,6,0"/>
  <Button Name="SelNone" Content="Снять все"/>
 </StackPanel>
</Grid>
'@
$PickRowXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" CornerRadius="8" Background="#171B22" BorderBrush="#232831" BorderThickness="1" Padding="10,6" Margin="0,0,0,4" Cursor="Hand">
 <Grid>
  <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <CheckBox Name="C" VerticalAlignment="Center" Margin="0,0,10,0"/>
  <StackPanel Grid.Column="1" VerticalAlignment="Center">
   <WrapPanel>
    <TextBlock Name="T" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" Margin="0,0,8,0" VerticalAlignment="Center"/>
    <Border Name="Badge" CornerRadius="6" Padding="6,0" VerticalAlignment="Center" Visibility="Collapsed"><TextBlock Name="BadgeT" FontSize="10.5" FontWeight="SemiBold"/></Border>
   </WrapPanel>
   <TextBlock Name="S" FontSize="11" Foreground="#8B93A1" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
  </StackPanel>
  <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,0,0">
   <Button Name="OpenBtn" Content="&#xE838;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" ToolTip="Открыть папку в Проводнике" Visibility="Collapsed"/>
   <Button Name="IgnoreBtn" Content="&#xE711;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" ToolTip="Скрыть навсегда (добавить в белый список)" Visibility="Collapsed"/>
  </StackPanel>
  <TextBlock Name="R" Grid.Column="3" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" VerticalAlignment="Center" Margin="10,0,2,0" Visibility="Collapsed"/>
 </Grid>
</Border>
'@
function Update-PickRow($row, [bool]$checked) {
    $row.Background = Brush $(if ($checked) { '#1A2233' } else { '#171B22' })
    $row.BorderBrush = Brush $(if ($checked) { '#355899' } else { '#232831' })
}
function Update-PickSummary {
    $p = $script:PickState
    if (-not $p) { return }
    $sel = @($p.Rows | Where-Object { $_.Cb.IsChecked })
    $txt = "Выбрано: $($sel.Count) из $($p.Rows.Count)"
    if ($p.ShowSize) {
        $sum = [long]0
        foreach ($r in $sel) { $sum += [long]$r.Item.Size }
        if ($sum -gt 0) { $txt += "  ·  $(Format-Size $sum)" }
    }
    $p.Summary.Text = $txt
    $p.ConfirmBtn.IsEnabled = ($sel.Count -gt 0)
}
function Show-PickOverlay($cfg) {
    Show-Overlay $cfg.Title $cfg.Sub
    if ($cfg.Box) { Add-OvBox $cfg.Box.Title $cfg.Box.Lines $cfg.Box.Bg $cfg.Box.Border $cfg.Box.Fg }
    $bar = New-Xaml $PickBarXaml
    $q = $bar.FindName('Q'); $q.Style = $script:Styles.Search
    $qh = $bar.FindName('QH')
    $bAll = $bar.FindName('SelAll'); $bAll.Style = $script:Styles.Btn; $bAll.Padding = '10,6'; $bAll.FontSize = 12
    $bNone = $bar.FindName('SelNone'); $bNone.Style = $script:Styles.Btn; $bNone.Padding = '10,6'; $bNone.FontSize = 12
    [void]$script:OvBody.Children.Add($bar)

    $list = New-Object Windows.Controls.StackPanel
    [void]$script:OvBody.Children.Add($list)

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($it in $cfg.Items) {
        $row = New-Xaml $PickRowXaml
        $cb = $row.FindName('C'); $cb.Style = $script:Styles.Check; $cb.IsChecked = [bool]$it.Checked
        $row.FindName('T').Text = $it.Title
        $subTb = $row.FindName('S')
        if ($it.Sub) { $subTb.Text = $it.Sub; $row.ToolTip = $it.Sub } else { $subTb.Visibility = 'Collapsed' }
        if ($it.Badge) {
            $b = $row.FindName('Badge'); $bt = $row.FindName('BadgeT')
            $b.Background = Brush $(if ($it.BadgeBg) { $it.BadgeBg } else { '#1E2430' })
            $bt.Foreground = Brush $(if ($it.BadgeFg) { $it.BadgeFg } else { '#9AA4B5' })
            $bt.Text = $it.Badge; $b.Visibility = 'Visible'
        }
        if ($it.Right) { $rt = $row.FindName('R'); $rt.Text = $it.Right; $rt.Visibility = 'Visible' }
        $openBtn = $row.FindName('OpenBtn')
        if ($it.OpenPath) {
            $openBtn.Style = $script:Styles.Btn; $openBtn.Padding = '6,3'; $openBtn.FontSize = 11; $openBtn.Margin = '0,0,4,0'
            $openBtn.Tag = $it.OpenPath; $openBtn.Visibility = 'Visible'
            $openBtn.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$($this.Tag)`"" })
        }
        $ignBtn = $row.FindName('IgnoreBtn')
        $entry = @{ Row = $row; Cb = $cb; OpenBtn = $openBtn; IgnoreBtn = $ignBtn; Item = $it; Search = "$($it.SearchText)".ToLowerInvariant() }
        if ($it.CanIgnore -and $it.OpenPath) {
            $ignBtn.Style = $script:Styles.Btn; $ignBtn.Padding = '6,3'; $ignBtn.FontSize = 11; $ignBtn.Margin = '0,0,2,0'
            $ignBtn.Tag = $entry; $ignBtn.Visibility = 'Visible'
            $ignBtn.Add_Click({
                $e = $this.Tag
                Add-IgnoredLeftover $e.Item.OpenPath
                $e.Cb.IsChecked = $false
                $e.Row.Visibility = 'Collapsed'
                $e.Search = ''
                Update-PickSummary
            })
        }
        Update-PickRow $row ([bool]$it.Checked)

        $cb.Tag = $entry; $row.Tag = $entry
        $cb.Add_Click({ Update-PickRow $this.Tag.Row ([bool]$this.IsChecked); Update-PickSummary })
        $row.Add_MouseLeftButtonUp({
            $e = $this.Tag
            if ($e.Cb.IsMouseOver -or $e.OpenBtn.IsMouseOver -or $e.IgnoreBtn.IsMouseOver) { return }
            $e.Cb.IsChecked = -not [bool]$e.Cb.IsChecked
            Update-PickRow $e.Row ([bool]$e.Cb.IsChecked); Update-PickSummary
        })
        [void]$list.Children.Add($row)
        $rows.Add($entry)
    }

    $summary = New-Object Windows.Controls.TextBlock
    $summary.Foreground = Brush '#AEB4BF'; $summary.FontSize = 12; $summary.VerticalAlignment = 'Center'
    [void]$script:OvLeft.Children.Add($summary)

    if ($cfg.ExtraBtn) { Add-OvButton $cfg.ExtraBtn.Text $cfg.ExtraBtn.Action $null }
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Удалить отмеченное' {
        $p = $script:PickState
        $sel = @($p.Rows | Where-Object { $_.Cb.IsChecked } | ForEach-Object { $_.Item.Data })
        & $p.OnConfirm $sel
    } $null 'Primary'
    $confirmBtn = $script:OvButtons.Children[$script:OvButtons.Children.Count - 1]

    $script:PickState = @{ Rows = $rows.ToArray(); ShowSize = [bool]$cfg.ShowSize; Summary = $summary; ConfirmBtn = $confirmBtn; OnConfirm = $cfg.OnConfirm; Qh = $qh; Q = $q }
    $q.Add_TextChanged({
        $p = $script:PickState; $f = $p.Q.Text.Trim().ToLowerInvariant()
        $p.Qh.Visibility = $(if ($p.Q.Text) { 'Collapsed' } else { 'Visible' })
        foreach ($r in $p.Rows) {
            $r.Row.Visibility = $(if (-not $f -or $r.Search.Contains($f)) { 'Visible' } else { 'Collapsed' })
        }
    })
    $bAll.Add_Click({
        foreach ($r in $script:PickState.Rows) {
            if ($r.Row.Visibility -eq 'Visible') { $r.Cb.IsChecked = $true; Update-PickRow $r.Row $true }
        }
        Update-PickSummary
    })
    $bNone.Add_Click({
        foreach ($r in $script:PickState.Rows) {
            if ($r.Row.Visibility -eq 'Visible') { $r.Cb.IsChecked = $false; Update-PickRow $r.Row $false }
        }
        Update-PickSummary
    })
    Update-PickSummary
}
# Окно выбора отключённых устройств или лишних драйверов
function Show-DrvCleanup($d) {
    $ghosts = $d.Action -eq 'ghosts'
    $rows = foreach ($it in $d.Items) {
        if ($ghosts) {
            @{ Title = $it.Name; Sub = $it.Id; Badge = $it.Class; BadgeBg = '#1E2430'; BadgeFg = '#9AA4B5'; Checked = $true; SearchText = "$($it.Name) $($it.Class) $($it.Id)"; Data = $it }
        } else {
            $dt = $(if ($it.Date) { ' от ' + ([datetime]$it.Date).ToString('dd.MM.yyyy') } else { '' })
            @{
                Title = "$($it.Provider) — $($it.Name)"
                Sub = "Версия $($it.Version)$dt · $($it.Class)"
                Badge = $(if ($it.Old) { 'старая версия' } else { $it.Class })
                BadgeBg = $(if ($it.Old) { '#2E2610' } else { '#1E2430' })
                BadgeFg = $(if ($it.Old) { '#F2CC60' } else { '#9AA4B5' })
                Checked = [bool]$it.Old
                SearchText = "$($it.Provider) $($it.Name) $($it.Version) $($it.Class)"
                Data = $it
            }
        }
    }
    $script:DrvCleanAction = $d.Action
    Show-PickOverlay @{
        Title = $(if ($ghosts) { 'Отключённые устройства' } else { 'Лишние драйверы' })
        Sub = $(if ($ghosts) {
                'Отмеченные записи будут удалены из системы. Подключите устройство снова — Windows установит его заново.'
            } else { 'Удалённый драйвер не вернуть без установщика. Если устройство подключается редко (принтер, донгл, телефон), оставьте его драйвер.' })
        Box = $(if (-not $ghosts) { @{ Title = 'Сначала удалите отключённые устройства'; Lines = @('Драйвер, который записан за отключённым устройством, Windows не удалит.', 'Отмечены только старые версии: новая версия того же драйвера остаётся.'); Bg = '#2A2311'; Border = '#6B5418'; Fg = '#F2CC60' } } else { $null })
        Items = @($rows)
        ShowSize = $false
        OnConfirm = { param($sel) Invoke-DrvCleanup $script:DrvCleanAction $sel }
    }
}
function Invoke-DrvCleanup([string]$action, $items) {
    if (-not $items.Count) { return }
    Show-Overlay 'Удаляю' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    if ($action -eq 'drivers') {
        $err = New-RestorePoint 'OknoTune: драйверы'
        if ($err) { Write-Log "Точка восстановления не создана: $err" }
    }
    $ok = 0; $fail = @(); $i = 0
    foreach ($it in $items) {
        $i++; $script:OvProgress.Value = 100 * $i / $items.Count
        $name = $(if ($action -eq 'ghosts') { $it.Name } else { "$($it.Provider) — $($it.Name) $($it.Version)" })
        $script:OvSub.Text = $name; Pump
        # без /force: используемый драйвер pnputil не удалит
        $out = $(if ($action -eq 'ghosts') { & pnputil.exe /remove-device $it.Id 2>&1 } else { & pnputil.exe /delete-driver $it.Inf 2>&1 })
        if ($LASTEXITCODE -eq 0) { $ok++; Write-Log "Удалено: $name" } else { $fail += $name; Write-Log "Не удалено: $name — $(($out | Out-String).Trim())" }
    }
    Show-Overlay 'Готово' "Удалено: $ok из $($items.Count)."
    if ($fail.Count) { Add-OvBox 'Не удалось удалить (драйвер используется или занят отключённым устройством; подробности в журнале)' $fail '#2A1416' '#6B2A2E' '#FF7B72' }
    Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Build-DevClean } $null 'Primary'
}
# Карточки остатков удалённых приложений и реестра; скан в фоне
function Build-LeftoverClean {
    if ($script:BgJobs['leftovers']) { return }
    $script:LeftoverList.Children.Clear(); $script:LeftoverList.RowDefinitions.Clear()
    $fns = @('Get-LeftoverCleanCards', 'Get-AppLeftoverFolders', 'Get-IgnoredLeftovers', 'Get-InstalledAppTokens', 'Get-NormalizedToken', 'Get-RegistryLeftovers', 'Resolve-CommandExe', 'Get-FilesSafe', 'Format-Size', 'Test-SafePath')
    Start-Bg 'leftovers' $fns @{ CleanRoots = $script:CleanRoots; Lad = $Lad } { param($sync) Get-LeftoverCleanCards $sync } $null {
        param($s)
        if ($s.Error) { Write-Log "Остатки приложений: $($s.Error)"; return }
        foreach ($d in @($s.Result)) { Add-Tile2 $script:LeftoverList (New-CleanActionCard $d { Show-LeftoverCleanup $this.Tag }) }
    }
}
function Show-LeftoverCleanup($d) {
    $isFiles = $d.Action -eq 'leftovers'
    $rows = foreach ($it in $d.Items) {
        if ($isFiles) {
            $isMsix = $it.Root -eq 'Packages (MSIX)'
            @{
                Title = $it.Name
                Sub = "$($it.Path) · изм. $($it.LastWrite)"
                Right = Format-Size $it.Size
                Badge = $it.Root
                BadgeBg = $(if ($isMsix) { '#1E2A44' } else { '#1E2430' })
                BadgeFg = $(if ($isMsix) { '#9DB4FF' } else { '#9AA4B5' })
                Size = [long]$it.Size
                Checked = [bool]$it.Checked
                OpenPath = $it.Path
                CanIgnore = ($it.Kind -ne 'installdir')
                SearchText = "$($it.Name) $($it.Path) $($it.Root)"
                Data = $it
            }
        } else {
            @{
                Title = $it.Name
                Sub = $it.Details
                Badge = $it.KindLabel
                BadgeBg = '#241D36'
                BadgeFg = '#C4A5FF'
                Checked = [bool]$it.Checked
                SearchText = "$($it.Name) $($it.KindLabel) $($it.Details)"
                Data = $it
            }
        }
    }
    $script:LeftoverAction = $d.Action
    $extraBtn = $null
    if ($isFiles) {
        $ignCount = (Get-IgnoredLeftovers).Count
        if ($ignCount -gt 0) { $extraBtn = @{ Text = "Скрытые ($ignCount)"; Action = { Show-IgnoredLeftovers } } }
    }
    Show-PickOverlay @{
        Title = $(if ($isFiles) { 'Остатки удалённых приложений' } else { 'Хвосты в реестре' })
        Sub = $(if ($isFiles) {
                'Отмеченные папки будут перемещены в Корзину (если путь длиннее 260 символов — удалены напрямую).'
            } else { 'Отмеченные записи ссылаются на несуществующие файлы. Перед удалением для каждой ветки сохранится .reg-бэкап.' })
        Box = $(if ($isFiles) {
                @{ Title = 'Проверьте список перед удалением'; Lines = @('Здесь могут оказаться portable-программы и сохранения игр, которых нет в списке установленных приложений.', 'По умолчанию отмечены только осиротевшие MSIX-пакеты.'); Bg = '#2A2311'; Border = '#6B5418'; Fg = '#F2CC60' }
            } else {
                @{ Title = 'Резервная копия реестра'; Lines = @("Бэкап сохраняется в $($script:DataDir)\reg-backups и добавляется в «Историю» для отката."); Bg = '#172336'; Border = '#284570'; Fg = '#8BB8FF' }
            })
        Items = @($rows)
        ShowSize = $isFiles
        ExtraBtn = $extraBtn
        OnConfirm = { param($sel) Invoke-LeftoverCleanup $script:LeftoverAction $sel }
    }
}
function Show-IgnoredLeftovers {
    $ign = @(Get-IgnoredLeftovers | Sort-Object)
    Show-Overlay 'Скрытые папки (белый список)' 'Эти папки исключены из сканирования остатков. Нажмите «Вернуть», чтобы снова показывать папку при сканировании.'
    if (-not $ign.Count) {
        Add-OvText 'Список пуст.' '#8B93A1'
    } else {
        foreach ($p in $ign) {
            $card = New-Object Windows.Controls.Border
            $card.CornerRadius = 8; $card.Background = Brush '#171B22'; $card.BorderBrush = Brush '#232831'; $card.BorderThickness = 1; $card.Padding = '10,7'; $card.Margin = '0,0,0,5'
            $g = New-Object Windows.Controls.Grid
            $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '*'
            $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = 'Auto'
            [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2)
            $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $p; $tb.Foreground = Brush '#E6E8EB'; $tb.FontSize = 12; $tb.VerticalAlignment = 'Center'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.ToolTip = $p
            $btn = New-AppButton 'Вернуть' @{ P = $p; Row = $card } 'Btn' {
                Remove-IgnoredLeftover $this.Tag.P
                $this.Tag.Row.Visibility = 'Collapsed'
            }
            $btn.Padding = '10,4'; $btn.FontSize = 11.5; $btn.Margin = '8,0,0,0'
            [Windows.Controls.Grid]::SetColumn($btn, 1)
            [void]$g.Children.Add($tb); [void]$g.Children.Add($btn)
            $card.Child = $g
            [void]$script:OvBody.Children.Add($card)
        }
        Add-OvButton 'Очистить список' { Clear-IgnoredLeftovers; $script:Overlay.Visibility = 'Collapsed'; Build-LeftoverClean } $null 'Warn'
    }
    Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Build-LeftoverClean } $null 'Primary'
}
function Show-SpaceAnalyzer {
    if ($script:BgJobs['space']) { return }
    Show-Overlay 'Что съело место?' 'Сканирую крупные папки профиля (от 50 МБ)…'
    $script:OvProgress.Visibility = 'Visible'; $script:OvProgress.IsIndeterminate = $true; Pump
    Add-OvButton 'Закрыть' { Hide-Overlay } $null
    Start-Bg 'space' @('Get-HeavyUserFolders', 'Get-FilesSafe') @{} { param($sync) Get-HeavyUserFolders $sync } {
        param($s)
        if ($s.Text) { $script:OvSub.Text = "Проверяю: $($s.Text)" }
    } {
        param($s)
        if ($script:Overlay.Visibility -ne 'Visible') { return }
        $script:OvProgress.IsIndeterminate = $false; $script:OvProgress.Visibility = 'Collapsed'
        if ($s.Error) { $script:OvSub.Text = "Ошибка сканирования: $($s.Error)"; return }
        $items = @($s.Result)
        if (-not $items.Count) { $script:OvSub.Text = 'Крупных папок (от 50 МБ) не найдено.'; return }
        $script:OvSub.Text = "Топ-$($items.Count) самых тяжёлых папок профиля пользователя:"
        $max = [Math]::Max(1L, [long]$items[0].Size)
        foreach ($it in $items) {
            $card = New-Object Windows.Controls.Border
            $card.CornerRadius = 8; $card.Background = Brush '#171B22'; $card.BorderBrush = Brush '#232831'; $card.BorderThickness = 1; $card.Padding = '10,7'; $card.Margin = '0,0,0,5'
            $sp = New-Object Windows.Controls.StackPanel
            $top = New-Object Windows.Controls.Grid
            $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '*'
            $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = 'Auto'
            [void]$top.ColumnDefinitions.Add($c1); [void]$top.ColumnDefinitions.Add($c2)
            $left = New-Object Windows.Controls.WrapPanel; $left.VerticalAlignment = 'Center'
            $nm = New-Object Windows.Controls.TextBlock; $nm.Text = $it.Name; $nm.FontSize = 12.5; $nm.FontWeight = 'SemiBold'; $nm.Foreground = Brush '#E6E8EB'; $nm.Margin = '0,0,8,0'
            $rt = New-Object Windows.Controls.TextBlock; $rt.Text = $it.Root; $rt.FontSize = 10.5; $rt.Foreground = Brush '#7FA8FF'; $rt.VerticalAlignment = 'Center'
            [void]$left.Children.Add($nm); [void]$left.Children.Add($rt)
            $right = New-Object Windows.Controls.StackPanel; $right.Orientation = 'Horizontal'; $right.VerticalAlignment = 'Center'
            $sz = New-Object Windows.Controls.TextBlock; $sz.Text = Format-Size $it.Size; $sz.FontSize = 12.5; $sz.FontWeight = 'SemiBold'; $sz.Foreground = Brush '#E6E8EB'; $sz.VerticalAlignment = 'Center'; $sz.Margin = '0,0,8,0'
            $ob = New-AppButton 'Открыть' $it.Path 'Btn' { Start-Process explorer.exe -ArgumentList "`"$($this.Tag)`"" }
            $ob.Padding = '8,3'; $ob.FontSize = 11; $ob.Margin = '0'
            [void]$right.Children.Add($sz); [void]$right.Children.Add($ob)
            [Windows.Controls.Grid]::SetColumn($right, 1)
            [void]$top.Children.Add($left); [void]$top.Children.Add($right)
            $pt = New-Object Windows.Controls.TextBlock; $pt.Text = $it.Path; $pt.FontSize = 10.5; $pt.Foreground = Brush '#8B93A1'; $pt.Margin = '0,2,0,4'; $pt.TextTrimming = 'CharacterEllipsis'; $pt.ToolTip = $it.Path
            $pb = New-Object Windows.Controls.ProgressBar; $pb.Height = 3; $pb.Maximum = $max; $pb.Value = [double]$it.Size; $pb.Foreground = Brush '#4F8CFF'; $pb.Background = Brush '#232A35'; $pb.BorderThickness = 0
            [void]$sp.Children.Add($top); [void]$sp.Children.Add($pt); [void]$sp.Children.Add($pb)
            $card.Child = $sp
            [void]$script:OvBody.Children.Add($card)
        }
    }
}
function Invoke-LeftoverCleanup([string]$action, $items, [scriptblock]$OnDone) {
    if (-not $items.Count) { return }
    Show-Overlay 'Удаляю' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    $isFiles = $action -eq 'leftovers'
    $backupDir = $(if (-not $isFiles) { Join-Path $script:DataDir ("reg-backups\" + (Get-Date -Format 'yyyyMMdd-HHmmss')) } else { $null })
    $regFiles = New-Object System.Collections.ArrayList
    $ok = 0; $fail = @(); $i = 0
    foreach ($it in $items) {
        $i++; $script:OvProgress.Value = 100 * $i / $items.Count
        $script:OvSub.Text = $it.Name; Pump
        if ($isFiles) {
            $extra = $(if ($it.ExtraAllowed) { $it.ExtraAllowed } else { '' })
            if (Remove-PathSafe $it.Path -Recycle -ExtraAllowed $extra) {
                $ok++; Write-Log "Остатки (в корзину): $($it.Path)"
            } else {
                $fail += "$($it.Name) ($($it.Path))"; Write-Log "Не удалось удалить остаток: $($it.Path)"
            }
        } else {
            $native = $(if ($it.NativePath) { $it.NativePath } else { $it.RegPath })
            $regOut = Backup-RegistryKey $native $backupDir "$i-$($it.Kind)-$($it.Name)"
            if (-not $regOut) {
                $fail += "$($it.Name) — не удалось сохранить .reg-бэкап"; Write-Log "Бэкап реестра не удался: $native"
                continue
            }
            try {
                if ($it.Kind -eq 'run') { Remove-ItemProperty -LiteralPath $it.RegPath -Name $it.ValueName -Force -ErrorAction Stop }
                else { Remove-Item -LiteralPath $it.RegPath -Recurse -Force -ErrorAction Stop }
                [void]$regFiles.Add($regOut)
                $ok++; Write-Log "Удалена запись реестра [$($it.KindLabel)]: $($it.Name) ($native)"
            } catch {
                $fail += "$($it.Name) — $($_.Exception.Message)"; Write-Log "Ошибка удаления записи реестра $($it.Name): $($_.Exception.Message)"
            }
        }
    }
    if (-not $isFiles -and $regFiles.Count -gt 0) {
        $snapFile = Join-Path $script:DataDir ('snapshot-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
        $snapEntry = [pscustomobject]@{ Id = 'clean:reg'; Title = "Очистка реестра ($($regFiles.Count))"; Enable = $true; State = 'off'
            Reg = @(); Svc = @(); Task = @(); Appx = @(); RegFile = $regFiles.ToArray() }
        ConvertTo-Json -InputObject @($snapEntry) -Depth 6 | Set-Content -Path $snapFile -Encoding UTF8
    }
    Show-Overlay 'Готово' "Удалено: $ok из $($items.Count)."
    if (-not $isFiles -and $ok -gt 0) { Add-OvText "Резервная копия реестра сохранена в: $backupDir (доступна в «Истории»)" '#8BB8FF' 12 '0,0,0,8' }
    if ($fail.Count) { Add-OvBox 'Не удалось удалить (нет прав или объект занят; подробности в журнале)' $fail '#2A1416' '#6B2A2E' '#FF7B72' }
    $script:LeftoverDone = $OnDone
    Add-OvButton 'Готово' {
        $script:Overlay.Visibility = 'Collapsed'
        if ($script:LeftoverDone) { & $script:LeftoverDone } else { Build-LeftoverClean; Update-CleanTotal }
    } $null 'Primary'
}
#endregion
