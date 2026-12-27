# WinSetup — установщик программ и личных настроек для Windows 11

Репозиторий: [ArkadiPorovozov/win-conf](https://github.com/ArkadiPorovozov/win-conf)

`WinSetup.ps1` ставит программы из официальных источников через встроенный в Windows 11 `winget` и применяет персональные настройки из папки `payload\`. Компилировать ничего не нужно: только встроенные PowerShell 5.1, `winget` и `WinSetup.cmd` как ярлык для запуска. Никаких EXE.

## Что входит в набор

| Программа | Источник | Настройки после установки |
|---|---|---|
| 7-Zip | `winget`: `7zip.7zip` | — |
| Git for Windows | `winget`: `Git.Git` | — |
| .NET SDK 10 (LTS) | `winget`: `Microsoft.DotNet.SDK.10` | — |
| Node.js (LTS) | `winget`: `OpenJS.NodeJS.LTS` | — |
| VSCodium | `winget`: `VSCodium.VSCodium` | `settings.json`, шрифты Monocraft, расширения |
| Mozilla Firefox | `winget`: `Mozilla.Firefox` | личный профиль `WinSetup` (расширения и настройки, без вкладок) |
| Spotify + SpotX | `winget`: `Spotify.Spotify` | патч SpotX |
| Adobe Photoshop CS6 (64 Bit) | локально из `payload\Adobe` | реестр и ярлыки (пользовательские настройки не входят) |

Если программа уже установлена, `winget` её пропускает, но настройки всё равно применяются. Исключение — Photoshop: если он уже установлен, он остаётся полностью нетронутым.

## Файлы

| Путь | Назначение |
|---|---|
| `WinSetup.ps1` | пресет (`Get-Preset` в начале файла) + движок установки |
| `WinSetup.cmd` | запуск двойным кликом (обход ExecutionPolicy только для этого запуска) |
| `payload\` | локальные файлы: настройки, шрифты, профиль Firefox, VSIX, Photoshop (~628 МБ, 1210 файлов) |
| `README.md` | эта справка |

Содержимое `payload\`:

```
payload\
  VSCodium\
    settings.json
    extensions\factoriomod-debug-2.1.8.vsix   (553 КБ; этого расширения нет в Open VSX)
  Fonts\
    Monocraft-nerd-fonts-patched.ttc          (32 МБ)
    MonocraftLight.ttf
    MonocraftLight-Italic.ttf
  Firefox\
    profile\                                  (~70 МБ)
      prefs.js, user.js, chrome\userChrome.css, chrome\userContent.css
      extension-settings.json, extension-preferences.json
      extensions\*.xpi                        (27 файлов)
      storage\default\moz-extension+++*       (данные расширений, 16 каталогов)
      storage-sync-v2.sqlite (+ -wal, -shm)
  Adobe\
    Adobe Photoshop CS6 (64 Bit)\             (521 МБ, 1078 файлов) — копия установленной программы
```

> **Про репозиторий:** папка `payload\Adobe\` (проприетарные файлы Adobe Photoshop CS6) в публичный репозиторий не входит — она исключена через `.gitignore` и должна лежать рядом с `WinSetup.ps1` локально. Остальные файлы `payload\` в репозитории есть. Если папки `payload\Adobe\` нет, пункт Photoshop не сработает (в разделе «ПРОБЛЕМЫ» будет ошибка); чтобы поставить Photoshop, скопируйте туда установленную `Adobe Photoshop CS6 (64 Bit)`.

## Запуск

Двойной клик по `WinSetup.cmd` или из консоли:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\WinSetup.ps1
```

- Для установки нужны права администратора: без них скрипт сам перезапустится с запросом UAC. `-List` и `-DryRun` работают без прав администратора.
- После старта показывается план и запрос «Нажми Enter»; окно в конце ждёт нажатия клавиши (отключается ключом `-NoPause`).
- Лог: `%LOCALAPPDATA%\WinSetup\logs\setup-ГГГГММДД-ЧЧММСС.log`.

### Ключи

```
-List              показать список программ и настроек из пресета и выйти
-DryRun            показать план (что будет установлено и настроено) без изменений
-Only <id|имя>     обработать только одну программу (id winget или часть названия)
-NoSettings        установить программы, не применяя настройки
-Yes               не спрашивать подтверждение старта
-NoPause           не ждать нажатия клавиши в конце
-Help              справка
```

Примеры:

```
WinSetup.cmd -List
WinSetup.cmd -DryRun -NoPause
WinSetup.cmd -Only VSCodium
WinSetup.cmd -Only "Spotify"
WinSetup.cmd -Only Firefox -DryRun
```

Коды возврата: `0` — успех, `1` — были ошибки установки/настроек, `2` — `winget` недоступен или в `-Only` не найдено ни одной программы.

## Поведение по программам

### VSCodium

1. Ставится `winget`-пакетом `VSCodium.VSCodium`, если ещё не установлен (тихая установка).
2. Шрифты Monocraft (`ttc` + два `ttf`) копируются в `%LOCALAPPDATA%\Microsoft\Windows\Fonts` и регистрируются для пользователя в `HKCU\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts` (плюс уведомление Windows о новых шрифтах). Уже загруженный в сессию Windows шрифт заблокирован, поэтому идентичный файл повторно не перезаписывается.
3. `payload\VSCodium\settings.json` копируется в `%APPDATA%\VSCodium\User\settings.json`. Существующий файл один раз сохраняется рядом как `settings.json.backup`.
4. Расширения ставятся через CLI VSCodium (`codium.cmd`; ищется в `Program Files`, `%LOCALAPPDATA%\Programs\VSCodium`, `PATH` и реестре установленных программ):
   - 30 расширений по id из Open VSX (устанавливаются только отсутствующие; при сбое — одна повторная попытка);
   - `factoriomod-debug-2.1.8.vsix` из `payload` через `--install-extension <путь> --force` (его нет в Open VSX).
   Если `codium.cmd` не найден или часть расширений не установилась, это попадёт в раздел «ПРОБЛЕМЫ» и код возврата `1`.

### Firefox

Профиль `WinSetup` создаётся из `payload\Firefox\profile`.

- **Если у Firefox ещё нет профилей** (чистая установка) — профиль становится основным: пишутся `profiles.ini` и `installs.ini` под стандартный id установки Firefox x64 en-US (`308046B0AF4A39CB`), так что обычный ярлык Firefox сразу запускает его.
- **Если профили уже есть** — добавляется второй профиль `WinSetup` (в `profiles.ini` дописывается `[ProfileN]`, профиль по умолчанию и существующие профили не меняются; перед изменением создаётся `profiles.ini.winsetup-backup`). На рабочем столе создаётся ярлык **«Firefox (WinSetup)»** → `firefox.exe -P "WinSetup" -no-remote`.
- Повторный запуск дубликат не создаёт: если профиль `WinSetup` уже есть, его файлы не перезаписываются (ярлык при необходимости обновляется).
- В `payload` перенесены только расширения (`extensions\*.xpi`), их настройки и данные (`storage\default`, `extension-settings.json`, `extension-preferences.json`), `user.js` (Monocraft + `userChrome.css`/`userContent.css`), оформление и нужные `prefs.js` (включая `extensions.webextensions.uuids` для данных расширений). **Не переносятся** вкладки/сессии, история, закладки, cookies, пароли, поисковые настройки, разрешения и прочие машинно-зависимые данные. В `prefs.js` принудительно задано `browser.startup.page = 1` (домашняя страница вместо восстановления сессии).
- Профиль в `payload` снят с запущенного Firefox; чтобы копия была консистентной, при обновлении `payload` Firefox лучше закрыть. Скрипт установки сам Firefox не закрывает — если он запущен во время настройки, изменения `profiles.ini` применятся при следующем запуске (лучше закрыть Firefox перед запуском WinSetup).

### Spotify + SpotX

1. Spotify ставится `winget`-пакетом `Spotify.Spotify`, если ещё не установлен. Если уже установлен — `winget` пропускается, но SpotX всё равно применяется.
2. Запущенный Spotify закрывается.
3. Скачивается и выполняется официальный скрипт [SpotX-Official/SpotX](https://github.com/SpotX-Official/SpotX) (`run.ps1` с GitHub; при сбое — зеркало `spotx-official.github.io/SpotX/run.ps1`) с авто-аргументами из официального `Install_Auto.bat`:

```
-new_theme -confirm_spoti_recomended_over -confirm_uninstall_ms_spoti
-podcasts_off -adsections_off -block_update_on -lyrics_stat spotify -no_pause
```

Без `-start_spoti` — Spotify после патча не запускается. Нужен интернет. SpotX — сторонний скрипт со своими действиями (в частности, по умолчанию добавляет исключение в Microsoft Defender); его вывод полностью пишется в лог. Успехом считается код выхода `0` и сообщение о завершении установки; если скрипт был остановлен — это ошибка.

### Adobe Photoshop CS6 (64 Bit)

- Установка **локальная**, из `payload\Adobe\Adobe Photoshop CS6 (64 Bit)` (521 МБ) — в `winget` этот пакет не используется.
- Проверка «уже установлен»: `%ProgramFiles%\Adobe\Adobe Photoshop CS6 (64 Bit)\Photoshop.exe`, ключ `HKLM\SOFTWARE\Adobe\Photoshop\60.0` (`ApplicationPath`) или `App Paths\Photoshop.exe`. Если Photoshop уже есть (например, на этом ПК он стоит в `D:\Adobe`), установка полностью пропускается, ничего не перезаписывается.
- Если не установлен: папка копируется в `%ProgramFiles%\Adobe\Adobe Photoshop CS6 (64 Bit)`, прописываются:
  - `HKLM\SOFTWARE\Adobe\Photoshop\60.0`: `ApplicationPath`, `PluginPath`;
  - `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\Photoshop.exe`: путь по умолчанию и `Path`;
  - `HKCU\SOFTWARE\Adobe\Photoshop\60.0`: `uiLanguageKey CS6 = ru_RU`;
  - ярлыки на рабочем столе и в меню «Пуск»: «Adobe Photoshop CS6 (64 Bit)».
- Пользовательские настройки Photoshop (`%APPDATA%\Adobe\Adobe Photoshop CS6`) в `payload` не входят и не трогаются.

## Настройка пресета

Список программ и действий — в функции `Get-Preset` в начале `WinSetup.ps1`; формат подробно описан в комментарии над ней. Доступные типы действий:

| Тип | Что делает |
|---|---|
| `CopyFile` | копирует файл из `payload\` в `To` (один раз сохраняет старый файл как `<имя>.backup`; отключается `Backup = $false`) |
| `RegSet` | пишет значение в реестр (`Path`, `Name`, `Value`, `Kind`: `String`, `ExpandString`, `DWord`, `QWord`, `MultiString`) |
| `Run` | запускает команду скрыто с ожиданием (ненулевой код выхода — ошибка) |
| `InstallFont` | копирует шрифт в `%LOCALAPPDATA%\Microsoft\Windows\Fonts`, регистрирует в `HKCU` и подключает в текущей сессии |
| `VscodeExtensions` | ставит расширения VSCodium через `codium --install-extension`: `Ids` (Open VSX) и `Vsix` (локальные `.vsix` из `payload`) |
| `FirefoxProfile` | создаёт основной или второй профиль Firefox из снимка в `payload` и ярлык для второго профиля |
| `SpotX` | закрывает Spotify и запускает официальный SpotX с указанными аргументами |

Локальные программы (без `winget`) описываются полями `Note`, `Check` (скриптблок «уже установлено?») и `Install` (скриптблок установки, возвращает `$true` при успехе) — как Photoshop CS6 в пресете.

## Требования

- Windows 11 (нужен `winget` из «App Installer»; если его нет — поставьте из Microsoft Store, id `9NBLGGH4NNS1`).
- PowerShell 5.1 (встроен).
- Для скачивания пакетов, расширений VSCodium и SpotX — интернет.
- Для установки — права администратора (скрипт сам запрашивает UAC); `-List` и `-DryRun` работают без них.
