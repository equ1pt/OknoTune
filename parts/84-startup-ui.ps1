#region Startup UI
$SuXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" CornerRadius="8" Margin="0,0,0,6" Background="#171B22" BorderBrush="#232831" BorderThickness="1">
 <Grid>
  <Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Name="Stripe" CornerRadius="7,0,0,7"/>
  <StackPanel Grid.Column="1" Margin="10,7,6,7" VerticalAlignment="Center">
   <WrapPanel>
    <TextBlock Name="K" FontSize="10" FontWeight="SemiBold" Foreground="#6B7380" VerticalAlignment="Center"/>
    <Border Name="MissBadge" CornerRadius="6" Padding="6,0" Background="#2A1416" BorderBrush="#6B2A2E" BorderThickness="1" Margin="8,0,0,0" VerticalAlignment="Center" Visibility="Collapsed">
     <TextBlock Text="файл не найден" FontSize="10" FontWeight="SemiBold" Foreground="#FF7B72"/>
    </Border>
   </WrapPanel>
   <TextBlock Name="T" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
   <TextBlock Name="Cm" TextWrapping="NoWrap" TextTrimming="CharacterEllipsis" Foreground="#8B93A1" FontSize="11" Margin="0,2,0,0"/>
  </StackPanel>
  <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,8,0">
   <TextBlock Name="S" FontSize="11" VerticalAlignment="Center" Margin="0,0,8,0" TextTrimming="CharacterEllipsis" MaxWidth="220"/>
   <Button Name="OpenBtn" Content="&#xE838;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Padding="7,4" ToolTip="Открыть расположение файла" Visibility="Collapsed"/>
  </StackPanel>
  <CheckBox Name="C" Grid.Column="3" VerticalAlignment="Center" Margin="4,0,10,0"/>
 </Grid>
</Border>
'@
function Update-StartupCard($it) {
    if ($it.Toggle -and ($it.On -ne [bool]$it.Toggle.IsChecked)) {
        $it.StatusTb.Text = $(if ($it.Toggle.IsChecked) { 'будет: вернуть' } else { 'будет: убрать' })
        $it.StatusTb.Foreground = Brush '#7FA8FF'
        $it.Card.BorderBrush = Brush '#4F8CFF'
    } else {
        $it.StatusTb.Text = $(if ($it.OknoTuneOff) { 'отключено в OknoTune' } elseif ($it.TmOff) { 'отключено в Диспетчере задач' } else { '' })
        $it.StatusTb.Foreground = Brush $(if ($it.TmOff) { '#E3B341' } else { '#6B7380' })
        $it.Card.BorderBrush = Brush '#232831'
    }
}
function Update-StartupPending {
    $n = 0
    foreach ($it in $script:StartupItems) { if ($it.Toggle -and ($it.On -ne [bool]$it.Toggle.IsChecked)) { $n++ } }
    $script:BtnSuApply.IsEnabled = $n -gt 0
    $script:BtnSuApply.Content = $(if ($n) { "Применить ($n)" } else { 'Применить' })
    $on = @($script:StartupItems | Where-Object { $_.On }).Count
    $script:SuSummary.Text = "Записей: $($script:StartupItems.Count)  ·  запускается при входе: $on. Зелёная полоска — активно, жёлтая — отключено в Диспетчере задач, серая — отключено здесь."
}
function Filter-Startup {
    if (-not $script:StartupItems) { return }
    $q = $(if ($script:SuSearch) { $script:SuSearch.Text.Trim() } else { '' })
    foreach ($it in $script:StartupItems) {
        if (-not $it.Card) { continue }
        $txt = "$($it.Name) $($it.Command) $($it.Label)"
        $vis = (-not $q -or $txt.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        $it.Card.Visibility = $(if ($vis) { 'Visible' } else { 'Collapsed' })
    }
}
function Build-Startup {
    $script:SuList.Children.Clear()
    $script:SuStatus.Text = 'Проверяю автозагрузку…'; Pump
    $script:StartupItems = @(Get-StartupItems | Sort-Object Kind, Name)
    foreach ($it in $script:StartupItems) {
        $card = New-Xaml $SuXaml
        $card.FindName('K').Text = $it.Label.ToUpper()
        $card.FindName('T').Text = $it.Name
        $cm = $card.FindName('Cm'); $cm.Text = $it.Command; $cm.ToolTip = $it.Command
        $card.FindName('Stripe').Background = Brush $(if ($it.Missing) { '#F85149' } elseif ($it.OknoTuneOff) { '#6B7380' } elseif ($it.TmOff) { '#D29922' } else { '#3FB950' })
        if ($it.Missing) { $card.FindName('MissBadge').Visibility = 'Visible' }
        $openBtn = $card.FindName('OpenBtn')
        $exeOk = $false
        if ($it.ExePath -and -not $it.Missing) {
            $exeOk = try { Test-Path -LiteralPath $it.ExePath -ErrorAction SilentlyContinue } catch { $false }
        }
        if ($exeOk) {
            $openBtn.Style = $script:Styles.Btn; $openBtn.Padding = '7,4'; $openBtn.FontSize = 12
            $openBtn.Tag = $it.ExePath; $openBtn.Visibility = 'Visible'
            $openBtn.Add_Click({ Start-Process explorer.exe -ArgumentList "/select,`"$($this.Tag)`"" })
        }
        $cb = $card.FindName('C'); $cb.Style = $script:Styles.Toggle; $cb.IsChecked = $it.On; $cb.Tag = $it
        $cb.Add_Click({ Update-StartupCard $this.Tag; Update-StartupPending })
        $it | Add-Member -MemberType NoteProperty -Name Card -Value $card -Force
        $it | Add-Member -MemberType NoteProperty -Name Toggle -Value $cb -Force
        $it | Add-Member -MemberType NoteProperty -Name StatusTb -Value $card.FindName('S') -Force
        [void]$script:SuList.Children.Add($card)
    }
    $script:StartupBuilt = $true
    if (-not $script:StartupItems.Count) { $script:SuStatus.Text = 'В автозагрузке пусто.' }
    else { $script:SuStatus.Text = 'Переключатель включён — программа запускается при входе в Windows.' }
    Filter-Startup
    Update-StartupPending
}
function Confirm-Startup {
    $changes = @($script:StartupItems | Where-Object { $_.Toggle -and ($_.On -ne [bool]$_.Toggle.IsChecked) })
    if (-not $changes.Count) { return }
    Show-Overlay 'Что изменится в автозагрузке' "Изменений: $($changes.Count). Перед применением сохранится снимок для отката."
    foreach ($it in $changes) {
        Add-OvLine $it.Name $(if ($it.Toggle.IsChecked) { '  —  вернуть в автозагрузку' } else { '  —  убрать из автозагрузки' }) $(if ($it.Toggle.IsChecked) { '#3FB950' } else { '#6B7380' })
    }
    Add-OvBox 'Обратите внимание' @('Некоторые программы прописывают себя в автозагрузку заново при очередном запуске.',
        'Отключённое можно вернуть здесь в любой момент — или откатить всё сразу через «Историю».') '#2A2311' '#6B5418' '#F2CC60'
    Add-OvButton 'Назад' { Hide-Overlay } $null
    Add-OvButton 'Применить' { Invoke-StartupApply } $null 'Primary'
}
function Invoke-StartupApply {
    $changes = @($script:StartupItems | Where-Object { $_.Toggle -and ($_.On -ne [bool]$_.Toggle.IsChecked) })
    Show-Overlay 'Применяю изменения' 'Не закрывайте окно'
    $script:OvProgress.Visibility = 'Visible'; Pump
    $snap = @($changes | ForEach-Object { Get-StartupSnap $_ ([bool]$_.Toggle.IsChecked) })
    $file = Join-Path $script:DataDir ('snapshot-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
    ConvertTo-Json -InputObject $snap -Depth 6 | Set-Content -Path $file -Encoding UTF8
    $ok = @(); $bad = @(); $i = 0
    foreach ($it in $changes) {
        $i++; $script:OvProgress.Value = 100 * $i / $changes.Count
        Write-Log ('Автозагрузка: {0} — {1}' -f $it.Name, $(if ($it.Toggle.IsChecked) { 'включаю' } else { 'отключаю' })); Pump
        try {
            Set-StartupState $it ([bool]$it.Toggle.IsChecked)
            $ok += "$($it.Name)  —  $(if ($it.Toggle.IsChecked) { 'в автозагрузке' } else { 'убрано из автозагрузки' })"
        } catch { $bad += "$($it.Name): $($_.Exception.Message)"; Write-Log "Ошибка автозагрузки «$($it.Name)»: $($_.Exception.Message)" }
    }
    Write-Log "Автозагрузка: изменено $($ok.Count), ошибок $($bad.Count)"
    Build-Startup
    Show-Result $(if ($bad.Count) { 'Готово, но есть ошибки' } else { 'Готово' }) $ok $bad $false
}
#endregion
