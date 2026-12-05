<#
  Обновление скриншотов в docs/*.png через встроенный режим -Snapshot.
  Запуск: powershell -ExecutionPolicy Bypass -File scripts\update-shots.ps1
#>
$root = Split-Path $PSScriptRoot -Parent
$script = Join-Path $root 'OknoTune.ps1'
$docs = Join-Path $root 'docs'
if (-not (Test-Path -LiteralPath $docs)) { New-Item -ItemType Directory -Force -Path $docs | Out-Null }

foreach ($v in 'home', 'list', 'fixes', 'apps', 'clean', 'uninstall') {
    $out = Join-Path $docs "$v.png"
    Write-Host "Снимок $v -> $out"
    powershell -NoProfile -ExecutionPolicy Bypass -File $script -Snapshot $out -View $v
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $out)) {
        throw "Не удалось снять скриншот для $v"
    }
}
Write-Host "Готово: скриншоты в $docs обновлены"
