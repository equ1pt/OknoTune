# Правила работы с проектом OknoTune

## Архитектурные инварианты
- **Модель распространения:** сохранять однофайловый `OknoTune.ps1` (запуск через `irm ... | iex` и лаунчер `OknoTune.exe`). Не предлагать переписывание в тяжёлый бинарный GUI-фреймворк, ломающий `irm | iex` и прозрачность исходного кода.
- **Источники правды:** править модули в `parts/*.ps1` и `launcher/OknoTune.cs`, затем собирать `OknoTune.ps1`, `OknoTune.ps1.sha256` и `OknoTune.exe` через `build.ps1`. Не редактировать `OknoTune.ps1` вручную.

## PowerShell 5.1, C# 5 и производительность
- **Единый `Add-Type` (C# 5):** весь встроенный C#-код (`WT.Native`, `WT.Disp`, `WT.FastFs`) держать в одном блоке `Add-Type` в `parts/10-helpers.ps1` с гардом `if (-not ('WT.FastFs' -as [type]))`. Использовать строго синтаксис C# 5 (.NET Framework 4.x): без интерполяции `$""`, `nameof`, `out var`, `?.` и expression-bodied методов.
- **Быстрый обход ФС:** для подсчёта размеров папок, поиска остатков и анализатора места не использовать рекурсивный `Get-ChildItem`; использовать `[WT.FastFs]` (`GetDirSize`, `GetDirSizeParallel`, `GetFilesOlderThan`, `RemoveEmptySubdirs`), сохраняя `Test-SafePath` и пропуск reparse points.
- **Производительность WPF:**
  - не возвращать синхронный `Build-List` в `Initialize-Ui` — список твиков должен строиться лениво через `Ensure-ListBuilt` (при открытии `list`, пресетов, сброса, завершении мастера или импорте/экспорте профиля);
  - цвета создавать через `Brush` (кэширует и вызывает `.Freeze()`), карточки в `Render-UninstallList` переиспользовать через `$it.Card`, в циклах не использовать `+=` для сборки массивов (`List[object]`).
- **Тестирование и кодировка:** файлы `parts/*.ps1` хранятся без UTF-8 BOM, тогда как `build.ps1` склеивает `OknoTune.ps1` с UTF-8 BOM (обязательно для кириллицы в PowerShell 5.1). Поэтому автотесты и замеры запускать на собранном `OknoTune.ps1`, а не прямым dot-sourcing `parts/*.ps1`.

## Обязательные проверки после правок
1. Пересобрать: `powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1`
2. Проверить логику: `powershell -NoProfile -ExecutionPolicy Bypass -File OknoTune.ps1 -Selftest` (код выхода `0`).
3. При правках UI/представлений прогнать `-Snapshot` во временный путь (`$env:TEMP`) для затронутых экранов (`home`, `list`, `clean`, `uninstall`, `review` и др.) и удалить временные PNG после проверки.
