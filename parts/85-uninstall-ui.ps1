#region Uninstall UI
$UnCardXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" CornerRadius="8" Margin="0,0,0,6" Background="#171B22" BorderBrush="#232831" BorderThickness="1">
 <Grid>
  <Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Name="Stripe" CornerRadius="7,0,0,7" Background="#4F8CFF"/>
  <StackPanel Grid.Column="1" Margin="10,7,6,7" VerticalAlignment="Center">
   <WrapPanel>
    <TextBlock Name="T" FontSize="12.5" FontWeight="SemiBold" Foreground="#E6E8EB" Margin="0,0,8,0" VerticalAlignment="Center"/>
    <Border Name="Ver" CornerRadius="6" Padding="6,0" Background="#1E2430" VerticalAlignment="Center" Visibility="Collapsed"><TextBlock Name="VerT" FontSize="10.5" Foreground="#9AA4B5"/></Border>
   </WrapPanel>
   <TextBlock Name="S" FontSize="11" Foreground="#8B93A1" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
  </StackPanel>
  <TextBlock Name="Sz" Grid.Column="2" FontSize="12" Foreground="#AEB4BF" VerticalAlignment="Center" Margin="8,0,10,0" MinWidth="56" TextAlignment="Right"/>
  <Button Name="Del" Grid.Column="3" Content="Удалить" VerticalAlignment="Center" Margin="0,0,10,0"/>
 </Grid>
</Border>
'@
$script:UnSortBySize = $false
$script:UnShowStore = $false
function Get-ActiveUninstallList { $(if ($script:UnShowStore) { $script:UninstallStoreApps } else { $script:UninstallApps }) }
function Filter-Uninstall {
    $src = @(Get-ActiveUninstallList)
    if (-not $src.Count -and -not $script:UnBuilt) { return }
    $q = $(if ($script:UnSearch) { $script:UnSearch.Text.Trim() } else { '' })
    $shown = 0
    foreach ($it in $src) {
        if (-not $it.Card) { continue }
        $txt = "$($it.Name) $($it.Publisher) $($it.Version)"
        $vis = (-not $q -or $txt.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        $it.Card.Visibility = $(if ($vis) { 'Visible' } else { 'Collapsed' })
        if ($vis) { $shown++ }
    }
    $kindTxt = $(if ($script:UnShowStore) { 'Приложений Store (MSIX)' } else { 'Программ' })
    $script:UnStatus.Text = "${kindTxt}: $shown из $($src.Count). После удаления OknoTune предложит убрать оставшиеся файлы."
}
function Render-UninstallList {
    $script:UnList.Children.Clear()
    $src = @(Get-ActiveUninstallList)
    $ordered = $(if ($script:UnSortBySize -and -not $script:UnShowStore) { @($src | Sort-Object @{ Expression = { $_.SizeBytes }; Descending = $true }, Name) } else { @($src | Sort-Object Name) })
    foreach ($it in $ordered) {
        if ($it.Card) { [void]$script:UnList.Children.Add($it.Card); continue }
        $card = New-Xaml $UnCardXaml
        $card.FindName('T').Text = $it.Name
        if ($it.Version) { $card.FindName('VerT').Text = $it.Version; $card.FindName('Ver').Visibility = 'Visible' }
        if ($it.IsStore) { $card.FindName('Stripe').Background = Brush '#A371F7' }
        $sub = @($(if ($it.IsStore) { 'Store (MSIX)' }), $it.Publisher, $it.InstallLocation) | Where-Object { $_ }
        $sTb = $card.FindName('S')
        if ($sub.Count) { $sTb.Text = $sub -join '  ·  '; $card.ToolTip = $it.InstallLocation } else { $sTb.Visibility = 'Collapsed' }
        $card.FindName('Sz').Text = $(if ($it.SizeBytes -gt 0) { Format-Size $it.SizeBytes } else { '' })
        $btn = $card.FindName('Del'); $btn.Style = $script:Styles.Warn; $btn.Padding = '10,4'; $btn.FontSize = 11.5; $btn.Tag = $it
        $btn.Add_Click({ Confirm-UninstallApp $this.Tag })
        $it | Add-Member -MemberType NoteProperty -Name Card -Value $card -Force
        [void]$script:UnList.Children.Add($card)
    }
    Filter-Uninstall
}
function Build-Uninstall {
    $script:UnStatus.Text = 'Читаю список программ…'; Pump
    $script:UninstallApps = @(Get-UninstallableApps)
    $script:UninstallStoreApps = @(Get-UninstallableStoreApps)
    $script:UnBuilt = $true
    Render-UninstallList
}
function Confirm-UninstallApp($app) {
    Show-Overlay 'Удалить программу?' $app.Name
    if ($app.IsStore) {
        Add-OvLine 'Шаг 1' '  —  удалит Store/MSIX-пакет для вашей учётной записи (можно вернуть через Microsoft Store)' '#A371F7'
        Add-OvLine 'Шаг 2' '  —  проверит оставшуюся папку данных в Packages (удаляется в Корзину)' '#D29922'
    } else {
        Add-OvLine 'Шаг 1' '  —  запустится штатный деинсталлятор программы' '#4F8CFF'
        Add-OvLine 'Шаг 2' '  —  OknoTune поищет оставшиеся папки и битые записи реестра (папки удалятся в Корзину)' '#D29922'
    }
    if ($app.InstallLocation) { Add-OvText "Расположение: $($app.InstallLocation)" '#8B93A1' 12 '0,8,0,0' }
    Add-OvButton 'Отмена' { Hide-Overlay } $null
    Add-OvButton 'Удалить' { param($a) Invoke-UninstallApp $a } $app 'Warn'
}
function Invoke-UninstallApp($app) {
    if ($app.IsStore) {
        Show-Overlay 'Удаляю приложение Store' $app.Name
        $script:OvProgress.Visibility = 'Visible'; $script:OvProgress.IsIndeterminate = $true; Pump
        Write-Log "Удаление Store-пакета: $($app.PackageFullName)"
        try {
            Remove-AppxPackage -Package $app.PackageFullName -ErrorAction Stop
        } catch {
            $script:OvProgress.IsIndeterminate = $false
            Show-Overlay 'Не удалось удалить приложение' $_.Exception.Message
            Add-OvButton 'Закрыть' { Hide-Overlay } $null 'Primary'
            return
        }
        $script:OvProgress.IsIndeterminate = $false
        $pkgPath = Join-Path $env:LOCALAPPDATA ("Packages\" + $app.PackageFamilyName)
        if ($app.PackageFamilyName -and (Test-Path -LiteralPath $pkgPath)) {
            $item = Get-Item -LiteralPath $pkgPath -Force -ErrorAction SilentlyContinue
            $sz = [long](@(Get-FilesSafe $pkgPath) | Measure-Object Length -Sum).Sum
            $fObj = @{ Kind = 'msix'; Name = $app.PackageFamilyName; Path = $pkgPath; Root = 'Packages (MSIX)'; Size = $sz; LastWrite = $(if ($item) { $item.LastWriteTime.ToString('dd.MM.yyyy') } else { '-' }); Checked = $true }
            Show-PickOverlay @{
                Title = "Остатки после $($app.Name)"
                Sub = 'Папка данных пакета в Packages осталась и может быть перемещена в Корзину.'
                Items = @(@{ Title = $fObj.Name; Sub = "$($fObj.Path) · изм. $($fObj.LastWrite)"; Right = Format-Size $sz; Badge = 'Packages (MSIX)'; BadgeBg = '#1E2A44'; BadgeFg = '#9DB4FF'; Size = $sz; Checked = $true; OpenPath = $pkgPath; CanIgnore = $false; SearchText = $pkgPath; Data = $fObj })
                ShowSize = $true
                OnConfirm = { param($sel) Invoke-LeftoverCleanup 'leftovers' $sel { Build-Uninstall } }
            }
            return
        }
        Show-Overlay 'Готово' "Приложение «$($app.Name)» удалено."
        Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Build-Uninstall } $null 'Primary'
        return
    }
    Show-Overlay 'Удаление программы' "Завершите удаление в окне деинсталлятора «$($app.Name)»…"
    $script:OvProgress.Visibility = 'Visible'; $script:OvProgress.IsIndeterminate = $true; Pump
    $u = $app.UninstallString.Trim()
    $exe = $null; $arg = ''
    if ($u -match '^"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
    elseif ($u -match '^([^\s]+\.exe)\s*(.*)$') { $exe = $Matches[1]; $arg = $Matches[2] }
    else { $exe = 'cmd.exe'; $arg = "/c $u" }
    Write-Log "Запуск деинсталлятора: $exe $arg"
    try {
        $p = $(if ($arg) { Start-Process -FilePath $exe -ArgumentList $arg -PassThru -ErrorAction Stop } else { Start-Process -FilePath $exe -PassThru -ErrorAction Stop })
        while (-not $p.HasExited) { Pump; Start-Sleep -Milliseconds 250 }
    } catch {
        $script:OvProgress.IsIndeterminate = $false
        Show-Overlay 'Не удалось запустить деинсталлятор' $_.Exception.Message
        Add-OvButton 'Закрыть' { Hide-Overlay } $null 'Primary'
        return
    }
    $script:OvSub.Text = 'Ищу оставшиеся файлы и записи реестра…'; Pump
    $tails = Find-AppTailLeftovers $app
    $script:OvProgress.IsIndeterminate = $false
    $rows = New-Object System.Collections.ArrayList
    foreach ($f in @($tails.Folders)) {
        [void]$rows.Add(@{
            Title = $f.Name; Sub = "$($f.Path) · изм. $($f.LastWrite)"; Right = Format-Size $f.Size
            Badge = $f.Root; BadgeBg = $(if ($f.Kind -eq 'installdir') { '#1E2A44' } else { '#1E2430' }); BadgeFg = $(if ($f.Kind -eq 'installdir') { '#9DB4FF' } else { '#9AA4B5' })
            Size = [long]$f.Size; Checked = [bool]$f.Checked; OpenPath = $f.Path; CanIgnore = $false
            SearchText = "$($f.Name) $($f.Path) $($f.Root)"; Data = @{ IsReg = $false; Item = $f }
        })
    }
    foreach ($r in @($tails.Reg)) {
        [void]$rows.Add(@{
            Title = $r.Name; Sub = $r.Details; Badge = $r.KindLabel; BadgeBg = '#241D36'; BadgeFg = '#C4A5FF'
            Size = [long]0; Checked = $true; SearchText = "$($r.Name) $($r.KindLabel) $($r.Details)"
            Data = @{ IsReg = $true; Item = $r }
        })
    }
    if (-not $rows.Count) {
        Show-Overlay 'Готово' "Программа «$($app.Name)» удалена. Остаточных папок и битых записей не найдено."
        Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Build-Uninstall } $null 'Primary'
        return
    }
    $script:TailAppName = $app.Name
    Show-PickOverlay @{
        Title = "Остатки после $($app.Name)"
        Sub = 'Папки удалятся в Корзину, для записей реестра сохранится .reg-бэкап в «Истории».'
        Items = $rows.ToArray()
        ShowSize = $true
        OnConfirm = {
            param($sel)
            $fItems = @($sel | Where-Object { -not $_.IsReg } | ForEach-Object { $_.Item })
            $rItems = @($sel | Where-Object { $_.IsReg } | ForEach-Object { $_.Item })
            if ($fItems.Count -and -not $rItems.Count) { Invoke-LeftoverCleanup 'leftovers' $fItems { Build-Uninstall } }
            elseif ($rItems.Count -and -not $fItems.Count) { Invoke-LeftoverCleanup 'regleftovers' $rItems { Build-Uninstall } }
            else {
                # удаляем сначала папки, затем ветки реестра
                Show-Overlay 'Доочистка' 'Удаляю выбранные остатки…'
                $script:OvProgress.Visibility = 'Visible'; Pump
                $ok = 0; $fail = @(); $total = $fItems.Count + $rItems.Count; $idx = 0
                foreach ($fi in $fItems) {
                    $idx++; $script:OvProgress.Value = 100 * $idx / $total; $script:OvSub.Text = $fi.Name; Pump
                    $extra = $(if ($fi.ExtraAllowed) { $fi.ExtraAllowed } else { '' })
                    if (Remove-PathSafe $fi.Path -Recycle -ExtraAllowed $extra) { $ok++; Write-Log "Доочистка (в корзину): $($fi.Path)" }
                    else { $fail += $fi.Path }
                }
                $bDir = Join-Path $script:DataDir ("reg-backups\" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
                $rFiles = New-Object System.Collections.ArrayList
                foreach ($ri in $rItems) {
                    $idx++; $script:OvProgress.Value = 100 * $idx / $total; $script:OvSub.Text = $ri.Name; Pump
                    $nat = $(if ($ri.NativePath) { $ri.NativePath } else { $ri.RegPath })
                    $rf = Backup-RegistryKey $nat $bDir "$idx-$($ri.Kind)-$($ri.Name)"
                    if (-not $rf) { $fail += $ri.Name; continue }
                    try {
                        if ($ri.Kind -eq 'run') { Remove-ItemProperty -LiteralPath $ri.RegPath -Name $ri.ValueName -Force -ErrorAction Stop }
                        else { Remove-Item -LiteralPath $ri.RegPath -Recurse -Force -ErrorAction Stop }
                        [void]$rFiles.Add($rf); $ok++
                    } catch { $fail += $ri.Name }
                }
                if ($rFiles.Count) {
                    $sf = Join-Path $script:DataDir ('snapshot-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
                    $se = [pscustomobject]@{ Id = 'clean:reg'; Title = "Доочистка реестра ($($script:TailAppName))"; Enable = $true; State = 'off'
                        Reg = @(); Svc = @(); Task = @(); Appx = @(); RegFile = $rFiles.ToArray() }
                    ConvertTo-Json -InputObject @($se) -Depth 6 | Set-Content -Path $sf -Encoding UTF8
                }
                Show-Overlay 'Готово' "Удалено остатков: $ok из $total."
                if ($fail.Count) { Add-OvBox 'Не удалось удалить' $fail '#2A1416' '#6B2A2E' '#FF7B72' }
                Add-OvButton 'Готово' { $script:Overlay.Visibility = 'Collapsed'; Build-Uninstall } $null 'Primary'
            }
        }
    }
}
#endregion