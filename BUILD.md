# Сборка MoonRoad 1.0.1 для Windows x64

[English](BUILD.en.md)

## Требования

- Windows x64, Git, Flutter с поддержкой Windows Desktop и Dart SDK, совместимый с `^3.14.0` в `pubspec.yaml`.
- Visual Studio с workload «Разработка классических приложений на C++», CMake и Windows SDK.
- Python 3 (лаунчер `py -3`), Windows PowerShell 5.1 x64, .NET Framework 4.x и Inno Setup 7 (проверенная совместимая версия).

Зафиксируйте фактические версии инструментов перед сборкой. `pubspec.lock` обоих Flutter-проектов хранится в Git. Компилятор установщика и бинарники Xray не входят в репозиторий.

## Ядро и исходники

В обычном терминале из корня репозитория:

```powershell
py -3 tools/check_source_pins.py
py -3 tools/prepare_core.py --check
```

Если ядро отсутствует, выполните `py -3 tools/prepare_core.py` (или передайте проверенный локальный архив через `--archive PATH`). Подготавливается Xray `v26.11.9` согласно `tools/core.lock.json`. Не меняйте закреплённые хеши, чтобы обойти ошибку проверки. `.gitattributes` сохраняет точные байты 29 закреплённых исходников упаковки, включая их исходные окончания строк.

## Анализ и чистая сборка клиента

```powershell
flutter clean
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build windows --release
```

Проверьте также `setup_ui`:

```powershell
Push-Location setup_ui
flutter pub get
flutter analyze --no-fatal-infos
flutter test
Pop-Location
```

Версия клиента задана в `pubspec.yaml`: `1.0.1+83`. Промежуточный комплект находится в `build/windows/x64/runner/Release`. Это входные данные упаковки, а не portable-дистрибутив. Не запускайте или регистрируйте привилегированную службу из пользовательского каталога сборки.

## Единый установщик

Используйте [инструкцию упаковки](installer/README.md). Например, из обычного Windows PowerShell 5.1 x64:

```powershell
powershell.exe -NoProfile -File tools/Build-MoonRoadFlutterSetup.ps1 -Compiler "C:\Program Files\Inno Setup 7\ISCC.exe" -SingleExe
```

Укажите реальный путь к `ISCC.exe`. Упаковка создаёт `MoonRoad-Setup-1.0.1-x64.exe` в соседней с репозиторием папке `builds` и выводит его SHA-256. Служба и ядро устанавливаются в защищённый каталог `%ProgramFiles%\MoonRoad-System\Service`.

`tools/Test-MoonRoadReleaseGate.ps1 -Build` — дополнительный комплексный сценарий сопровождающего. В текущей версии он привязан к локальной структуре `S:\MoonRoad` (каталог компилятора и резервных копий кэша). Для других машин используйте приведённые выше шаги; до выпуска проверьте также нативные тесты и [чек-лист приёмки](docs/release-checklist.md).

Публикуйте только испытанный единый установщик и соответствующие исходники, лицензионные уведомления и SHA-256. Не добавляйте приватные профили, серверные конфигурации, логи и ключи в Git.
