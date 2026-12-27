<#
.SYNOPSIS
    WinSetup — консольный установщик программ для Windows 11 (PowerShell 5.1+).
.DESCRIPTION
    Ставит программы с официальных источников через winget и применяет персональные настройки.
    Список программ и настроек — в секции "ПРЕСЕТ" ниже (функция Get-Preset).
    Локальные программы и файлы настроек лежат в папке payload рядом со скриптом.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\WinSetup.ps1
    .\WinSetup.ps1 -List
    .\WinSetup.ps1 -DryRun
    .\WinSetup.ps1 -Only 7zip.7zip
#>
[CmdletBinding()]
param(
    [switch]$List,        # показать список программ и настроек и выйти
    [switch]$DryRun,      # показать план без установки и изменений
    [string]$Only,        # обработать только одну программу (id winget или часть названия)
    [switch]$NoSettings,  # установить программы, не применяя настройки
    [switch]$Yes,         # не спрашивать подтверждение старта
    [switch]$NoPause,     # не ждать нажатия клавиши в конце
    [switch]$Help         # справка
)

# =====================================================================
#  ПРЕСЕТ: что устанавливаем и что настраиваем
# =====================================================================
#  Каждая программа — хэш-таблица:
#     Name       — название для вывода
#     Id         — точный id пакета в winget (проверяется через "winget list --id <Id> -e")
#     ExtraArgs  (необязательно) — массив доп. аргументов для "winget install"
#     Settings   (необязательно) — массив действий, выполняемых ПОСЛЕ установки
#                  (а если программа уже установлена — сразу):
#
#     @{ Type = 'CopyFile'; From = 'VendorApp\config.ini'; To = '%APPDATA%\VendorApp\config.ini' }
#         файл из папки payload\ копируется в To (переменные окружения раскрываются);
#         существующий файл один раз сохраняется рядом как <имя>.backup (отключить: Backup = $false)
#
#     @{ Type = 'RegSet'; Path = 'HKCU:\Software\VendorApp'; Name = 'SomeFlag'; Value = 1; Kind = 'DWord' }
#         запись значения в реестр. Kind: String | ExpandString | DWord | QWord | MultiString
#         (Kind по умолчанию — String; Name не указывать или '' — значение по умолчанию)
#
#     @{ Type = 'Run'; File = '%ProgramFiles%\VendorApp\app.exe'; Args = '--apply-settings' }
#         запуск команды (скрыто, с ожиданием; ненулевой код = ошибка)
#
#     @{ Type = 'InstallFont'; From = 'Fonts\Font.ttf'; Name = 'Font Name (TrueType)' }
#         кладёт шрифт в %LOCALAPPDATA%\Microsoft\Windows\Fonts и регистрирует его для пользователя
#
#     @{ Type = 'VscodeExtensions'; Ids = @('publisher.ext', ...); Vsix = @(@{ From = 'VSCodium\extensions\file.vsix'; Id = 'publisher.ext' }) }
#         ставит расширения VSCodium через "codium --install-extension": Ids — по id с Open VSX,
#         Vsix — локальные .vsix из payload (для расширений, которых нет в Open VSX)
#
#     @{ Type = 'FirefoxProfile'; Name = 'WinSetup'; Source = 'Firefox\profile'; ShortcutName = 'Firefox (WinSetup)' }
#         создаёт профиль Firefox из снимка payload\<Source>: если у Firefox ещё нет профилей —
#         делает его основным; если профили уже есть — добавляет второй профиль + ярлык на рабочем
#         столе, существующие профили не трогает. Повторный запуск дубликат не создаёт.
#         (Постоянный id установки Firefox x64 en-US по стандартному пути: InstallHash = 308046B0AF4A39CB.)
#
#     @{ Type = 'SpotX'; Args = @('-new_theme', '-no_pause', ...) }
#         закрывает Spotify и применяет патч SpotX (официальный скрипт SpotX-Official/SpotX с GitHub)
#
#  Программа может быть и локальной (без winget): тогда вместо Id указываются
#     Note     — короткое описание для -List / -DryRun
#     Check    — { скриптблок }, возвращает $true, если программа уже установлена
#     Install  — { скриптблок }, выполняет установку и возвращает $true при успехе
#  (см. пример с Photoshop CS6 в конце списка).

# -------------------- Photoshop CS6 (локальная установка из payload) --------------------

function Get-PhotoshopDestination {
    $pf = [Environment]::GetFolderPath('ProgramFiles')
    return (Join-Path $pf 'Adobe\Adobe Photoshop CS6 (64 Bit)')
}

function Test-PhotoshopCs6 {
    $exeName = 'Photoshop.exe'
    $dest = Get-PhotoshopDestination
    if (Test-Path -LiteralPath (Join-Path $dest $exeName) -PathType Leaf) { return $true }
    foreach ($key in @('HKLM:\SOFTWARE\Adobe\Photoshop\60.0', 'HKLM:\SOFTWARE\WOW6432Node\Adobe\Photoshop\60.0')) {
        try {
            $p = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).ApplicationPath
            if ($p -and (Test-Path -LiteralPath (Join-Path $p $exeName) -PathType Leaf)) { return $true }
        } catch { }
    }
    foreach ($key in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\Photoshop.exe', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\Photoshop.exe')) {
        try {
            $p = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).'(default)'
            if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $true }
        } catch { }
    }
    return $false
}

function Register-PhotoshopCs6 {
    param([string]$Destination)
    $appDir = $Destination.TrimEnd('\') + '\'
    $key = 'HKLM:\SOFTWARE\Adobe\Photoshop\60.0'
    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
    New-ItemProperty -LiteralPath $key -Name 'ApplicationPath' -Value $appDir -PropertyType String -Force | Out-Null
    New-ItemProperty -LiteralPath $key -Name 'PluginPath' -Value ($appDir + 'Plug-Ins\') -PropertyType String -Force | Out-Null
    $appKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\Photoshop.exe'
    if (-not (Test-Path -LiteralPath $appKey)) { New-Item -Path $appKey -Force | Out-Null }
    Set-Item -LiteralPath $appKey -Value ($appDir + 'Photoshop.exe')
    New-ItemProperty -LiteralPath $appKey -Name 'Path' -Value $Destination -PropertyType String -Force | Out-Null
    $userKey = 'HKCU:\SOFTWARE\Adobe\Photoshop\60.0'
    if (-not (Test-Path -LiteralPath $userKey)) { New-Item -Path $userKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $userKey -Name 'uiLanguageKey CS6' -Value 'ru_RU' -PropertyType String -Force | Out-Null
}

function New-PhotoshopShortcuts {
    param([string]$Destination)
    $exe = Join-Path $Destination 'Photoshop.exe'
    $targets = @()
    $desktop = [Environment]::GetFolderPath('Desktop')
    if ($desktop) { $targets += (Join-Path $desktop 'Adobe Photoshop CS6 (64 Bit).lnk') }
    $programs = [Environment]::GetFolderPath('Programs')
    if ($programs) { $targets += (Join-Path $programs 'Adobe Photoshop CS6 (64 Bit).lnk') }
    $shell = New-Object -ComObject WScript.Shell
    $made = 0
    foreach ($lnkPath in $targets) {
        try {
            $dir = Split-Path -Parent $lnkPath
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $lnk = $shell.CreateShortcut($lnkPath)
            $lnk.TargetPath = $exe
            $lnk.WorkingDirectory = $Destination
            $lnk.IconLocation = $exe + ',0'
            $lnk.Description = 'Adobe Photoshop CS6 (64 Bit)'
            $lnk.Save()
            $made++
        } catch {
            Write-Out ('    ! не удалось создать ярлык ' + $lnkPath + ': ' + $_.Exception.Message)
        }
    }
    if ($made -gt 0) { Write-Out ('    + ярлыки Photoshop: ' + $made) }
}

function Install-PhotoshopCs6 {
    $src = Join-Path $script:PayloadDir 'Adobe\Adobe Photoshop CS6 (64 Bit)'
    if (-not (Test-Path -LiteralPath (Join-Path $src 'Photoshop.exe') -PathType Leaf)) {
        Write-Out ('    ! в payload не найдена папка Photoshop: ' + $src)
        return $false
    }
    $dest = Get-PhotoshopDestination
    Write-Out ('  копирую Adobe Photoshop CS6 (64 Bit) в ' + $dest + ' (~520 МБ, это может занять минуту)...')
    $parent = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList @(('"' + $src + '"'), ('"' + $dest + '"'), '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:2', '/W:2') -WindowStyle Hidden -PassThru -Wait
    if ($rc.ExitCode -ge 8) {
        Write-Out ('    ! robocopy не смог скопировать Photoshop (код ' + $rc.ExitCode + ')')
        return $false
    }
    if (-not (Test-Path -LiteralPath (Join-Path $dest 'Photoshop.exe') -PathType Leaf)) {
        Write-Out '    ! после копирования не найден Photoshop.exe'
        return $false
    }
    try {
        Register-PhotoshopCs6 -Destination $dest
        Write-Out '    + реестр Photoshop прописан'
    } catch {
        Write-Out ('    ! ошибка записи в реестр Photoshop: ' + $_.Exception.Message)
        return $false
    }
    try { New-PhotoshopShortcuts -Destination $dest } catch { Write-Out ('    ! не удалось создать ярлыки Photoshop: ' + $_.Exception.Message) }
    Write-Out ('    + Adobe Photoshop CS6 (64 Bit) установлен в ' + $dest)
    return $true
}

# ---------------------------- сам пресет ----------------------------

function Get-Preset {
    return @{
        Title       = 'Мой набор программ для Windows 11'
        Description = @(
            '7-Zip, Git, .NET SDK 10, Node.js LTS, VSCodium (настройки + расширения + шрифты Monocraft).'
            'Firefox (расширения и настройки в отдельном профиле, без вкладок), Spotify + SpotX, Photoshop CS6.'
        )
        Apps        = @(
            @{ Name = '7-Zip'; Id = '7zip.7zip' }

            @{ Name = 'Git'; Id = 'Git.Git' }

            @{ Name = '.NET SDK 10 (LTS)'; Id = 'Microsoft.DotNet.SDK.10' }

            @{ Name = 'Node.js (LTS)'; Id = 'OpenJS.NodeJS.LTS' }

            @{
                Name = 'VSCodium'
                Id   = 'VSCodium.VSCodium'
                Settings = @(
                    # шрифты Monocraft (нужны для шрифтов из settings.json и для Firefox)
                    @{ Type = 'InstallFont'; From = 'Fonts\Monocraft-nerd-fonts-patched.ttc'; Name = 'Monocraft & Monocraft Italic & Monocraft Black & Monocraft Black Italic & Monocraft Bold & Monocraft Bold Italic & Monocraft SemiBold & Monocraft SemiBold Italic & Monocraft Light & Monocraft Light Italic & Monocraft ExtraLight & Monocraft ExtraLight Italic (TrueType)' }
                    @{ Type = 'InstallFont'; From = 'Fonts\MonocraftLight.ttf'; Name = 'Monocraft Light (TrueType)' }
                    @{ Type = 'InstallFont'; From = 'Fonts\MonocraftLight-Italic.ttf'; Name = 'Monocraft Light Italic (TrueType)' }

                    # пользовательские настройки
                    @{ Type = 'CopyFile'; From = 'VSCodium\settings.json'; To = '%APPDATA%\VSCodium\User\settings.json' }

                    # расширения: 30 с Open VSX по id + VSIX, которого нет в Open VSX
                    @{
                        Type = 'VscodeExtensions'
                        Ids  = @(
                            'tomblind.local-lua-debugger-vscode'
                            'asispts.neo-git-graph'
                            'paragdiwan.gitpatch'
                            'felipecaputo.git-project-manager'
                            'disjukr.json-type-checker'
                            'phil294.git-log--graph'
                            'ritwickdey.liveserver'
                            'readthedocs.rtdbin'
                            'formulahendry.code-runner'
                            'mvchain.five-deep-suite'
                            'intellsmi.comment-translate'
                            'earshinov.simple-alignment'
                            'yongsooim.alignargs'
                            'xscriptor.xscriptor-themes'
                            'rust-lang.rust-analyzer'
                            'continue.continue'
                            'vscjava.vscode-java-dependency'
                            'leonardssh.vscord'
                            'iliazeus.vscode-ansi'
                            'vadimcn.vscode-lldb'
                            'tamasfe.even-better-toml'
                            'ms-vscode.hexeditor'
                            'jnoortheen.nix-ide'
                            'saltcoreyan.json-format-sortcore'
                            'sumneko.lua'
                            'chouzz.vscode-better-align'
                            'vscjava.vscode-java-debug'
                            'redhat.java'
                            'echochamber.factorio-menu-designer'
                            'html-validate.vscode-html-validate'
                        )
                        Vsix = @(
                            @{ From = 'VSCodium\extensions\factoriomod-debug-2.1.8.vsix'; Id = 'justarandomgeek.factoriomod-debug' }
                        )
                    }
                )
            }

            @{
                Name = 'Mozilla Firefox'
                Id   = 'Mozilla.Firefox'
                Settings = @(
                    @{ Type = 'FirefoxProfile'; Name = 'WinSetup'; Source = 'Firefox\profile'; ShortcutName = 'Firefox (WinSetup)' }
                )
            }

            @{
                Name = 'Spotify + SpotX'
                Id   = 'Spotify.Spotify'
                Settings = @(
                    @{ Type = 'SpotX'; Args = @('-new_theme', '-confirm_spoti_recomended_over', '-confirm_uninstall_ms_spoti', '-podcasts_off', '-adsections_off', '-block_update_on', '-lyrics_stat', 'spotify', '-no_pause') }
                )
            }

            @{
                Name    = 'Adobe Photoshop CS6 (64 Bit)'
                Note    = 'копирование payload\Adobe\Adobe Photoshop CS6 (64 Bit) в Program Files'
                Check   = { Test-PhotoshopCs6 }
                Install = { Install-PhotoshopCs6 }
            }
        )
    }
}

# =====================================================================
#  ДВИЖОК (трогать не нужно)
# =====================================================================

$script:AnsiEsc       = [string][char]27
$script:Winget        = $null
$script:LogWriter     = $null
$script:LogPath       = $null
$script:PayloadDir    = Join-Path $PSScriptRoot 'payload'
$script:FontsDir      = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
$script:FontsRegPath  = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
$script:SpotXProcessName = 'Spotify'
$script:SpotXScriptUrl   = 'https://raw.githubusercontent.com/SpotX-Official/SpotX/refs/heads/main/run.ps1'
$script:SpotXMirrorUrl   = 'https://spotx-official.github.io/SpotX/run.ps1'

# ---------------------------- вывод и лог ----------------------------

function Write-Log([string]$Text) {
    if ($script:LogWriter) {
        try { $script:LogWriter.WriteLine($Text) } catch { }
    }
}

function Write-Out([string]$Text) {
    Write-Log $Text
    Write-Host $Text
}

function Write-Colored([string]$Text, [ConsoleColor]$Color) {
    Write-Log $Text
    Write-Host $Text -ForegroundColor $Color
}

function Write-WingetLine([string]$Text) {
    Write-Log $Text
    Write-Host $Text -ForegroundColor DarkGray
}

function Initialize-Log {
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'WinSetup\logs'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $script:LogPath = Join-Path $dir ('setup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
        $script:LogWriter = New-Object System.IO.StreamWriter($script:LogPath, $false, (New-Object System.Text.UTF8Encoding($false)))
        $script:LogWriter.AutoFlush = $true
    } catch {
        $script:LogWriter = $null
        $script:LogPath = $null
    }
}

function Complete-Script([int]$ExitCode) {
    if (-not $NoPause -and -not [Console]::IsInputRedirected) {
        Write-Host ''
        Write-Host 'Нажми любую клавишу для выхода...'
        try { [void][Console]::ReadKey($true) } catch { }
        Write-Host ''
    }
    if ($script:LogWriter) {
        try { $script:LogWriter.Flush(); $script:LogWriter.Close() } catch { }
        $script:LogWriter = $null
    }
    exit $ExitCode
}

function Show-Banner($Preset) {
    Write-Out '============================================================'
    Write-Out ('  WinSetup — ' + $Preset.Title)
    if ($Preset.Description) {
        foreach ($line in @($Preset.Description)) { Write-Out ('  ' + [string]$line) }
    }
    Write-Out '============================================================'
    Write-Out ''
}

function Get-AppTag($A) {
    if ($A.ContainsKey('Id') -and $A.Id) { return ('[' + [string]$A.Id + ']') }
    $note = 'локально'
    if ($A.ContainsKey('Note') -and $A.Note) { $note = 'локально: ' + [string]$A.Note }
    return ('[' + $note + ']')
}

function Show-List($Preset, $Apps) {
    Write-Host ('Пресет: ' + $Preset.Title + '  (программ: ' + $Apps.Count + ')')
    for ($i = 0; $i -lt $Apps.Count; $i++) {
        $a = $Apps[$i]
        Write-Host ('  ' + ($i + 1).ToString().PadLeft(2) + '. ' + $a.Name + '  ' + (Get-AppTag $a))
        if ($a.ContainsKey('Settings')) {
            foreach ($s in @($a.Settings)) { Write-Host ('        - ' + (Get-SettingDescription $s)) }
        }
    }
}

function Show-Help {
    Write-Host 'WinSetup — консольный установщик программ для Windows 11 (winget, официальные источники).'
    Write-Host ''
    Write-Host 'Использование: WinSetup.cmd [ключи]   (или: powershell -ExecutionPolicy Bypass -File .\WinSetup.ps1 [ключи])'
    Write-Host ''
    Write-Host '  -List              показать список программ и настроек из пресета и выйти'
    Write-Host '  -DryRun            показать план (что будет установлено и настроено) без изменений'
    Write-Host '  -Only <id|имя>     обработать только одну программу (id winget или часть названия)'
    Write-Host '  -NoSettings        установить программы, не применяя настройки'
    Write-Host '  -Yes               не спрашивать подтверждение старта'
    Write-Host '  -NoPause           не ждать нажатия клавиши в конце'
    Write-Host '  -Help              эта справка'
    Write-Host ''
    Write-Host 'Если запущено без прав администратора, скрипт сам запросит UAC для установки.'
    Write-Host 'Лог установки: %LOCALAPPDATA%\WinSetup\logs\setup-*.log'
}

function Format-Args([string[]]$ArgList) {
    $parts = foreach ($a in $ArgList) {
        if ($a -match '\s') { '"' + $a + '"' } else { $a }
    }
    return ($parts -join ' ')
}

function Get-FirstNonEmptyLine([string]$Text) {
    if (-not $Text) { return '' }
    foreach ($line in ($Text -split "`n")) {
        $t = $line.Trim()
        if ($t.Length -gt 0) { return $t }
    }
    return ''
}

function Format-Duration([TimeSpan]$T) {
    if ($T.TotalHours -ge 1) { return ('{0} ч {1} мин {2} с' -f [int]$T.TotalHours, $T.Minutes, $T.Seconds) }
    if ($T.TotalMinutes -ge 1) { return ('{0} мин {1} с' -f $T.Minutes, $T.Seconds) }
    return ('{0:0.0} с' -f $T.TotalSeconds)
}

# ---------------------------- winget ----------------------------

function Test-Admin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($id)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Find-Winget {
    $local = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $local) { return $local }
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Invoke-WingetCapture([string[]]$WingetArgs) {
    $lines = @(& $script:Winget @WingetArgs 2>&1 | ForEach-Object { [string]$_ })
    $code = $LASTEXITCODE
    return @{ ExitCode = $code; Output = ($lines -join "`n") }
}

function Test-Installed([string]$Id) {
    $r = Invoke-WingetCapture @('list', '--id', $Id, '-e', '--source', 'winget', '--accept-source-agreements', '--disable-interactivity')
    return ($r.ExitCode -eq 0)
}

function Invoke-WingetInstall([string[]]$WingetArgs) {
    $esc = $script:AnsiEsc
    & $script:Winget @WingetArgs 2>&1 | ForEach-Object {
        $line = [string]$_
        $line = $line -replace ($esc + '\[[0-9;?]*[ -/]*[@-~]'), ''
        $line = $line.TrimEnd("`r")
        $cr = $line.LastIndexOf("`r")
        if ($cr -ge 0) { $line = $line.Substring($cr + 1) }
        $line = $line.TrimEnd()
        if ($line.Length -gt 0) { Write-WingetLine ('      ' + $line) }
    }
    return $LASTEXITCODE
}

function Invoke-RobocopyHidden([string]$Source, [string]$Destination, [string]$Retries = '/R:1', [string]$Wait = '/W:1') {
    $rc = Start-Process -FilePath 'robocopy.exe' -ArgumentList @(('"' + $Source.TrimEnd('\') + '"'), ('"' + $Destination.TrimEnd('\') + '"'), '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', $Retries, $Wait) -WindowStyle Hidden -PassThru -Wait
    return $rc.ExitCode
}

# ---------------------------- настройки ----------------------------

function Expand-Vars([string]$Value) {
    if ($null -eq $Value) { return $null }
    return [Environment]::ExpandEnvironmentVariables($Value)
}

function Get-SettingDescription($S) {
    $type = ''
    if ($S.ContainsKey('Type')) { $type = [string]$S.Type }
    switch ($type) {
        'CopyFile' { return ('файл ' + $S.From + ' -> ' + $S.To) }
        'RegSet' {
            $name = '(по умолчанию)'
            if ($S.ContainsKey('Name') -and $S.Name) { $name = [string]$S.Name }
            $val = $S.Value
            if ($val -is [array]) { $val = ($val -join ', ') }
            return ('реестр ' + $S.Path + ' [' + $name + '] = ' + $val)
        }
        'Run' {
            $a = ''
            if ($S.ContainsKey('Args') -and $S.Args) { $a = ' ' + [string]$S.Args }
            return ('запустить: ' + $S.File + $a)
        }
        'InstallFont' { return ('шрифт ' + [string]$S.From + ' -> ' + [string]$S.Name) }
        'VscodeExtensions' {
            $n = 0
            if ($S.ContainsKey('Ids') -and $S.Ids) { $n = @($S.Ids).Count }
            $v = 0
            if ($S.ContainsKey('Vsix') -and $S.Vsix) { $v = @($S.Vsix).Count }
            $t = 'расширения VSCodium: ' + $n + ' с Open VSX'
            if ($v -gt 0) { $t += ' + ' + $v + ' VSIX из payload' }
            return $t
        }
        'FirefoxProfile' {
            $n = 'WinSetup'
            if ($S.ContainsKey('Name') -and $S.Name) { $n = [string]$S.Name }
            return ('профиль Firefox "' + $n + '" из payload (второй, если Firefox уже настроен; без вкладок)')
        }
        'SpotX' {
            $a = ''
            if ($S.ContainsKey('Args') -and $S.Args) { $a = ' ' + (@($S.Args) -join ' ') }
            return ('SpotX (патч Spotify):' + $a)
        }
        default { return ('неизвестное действие: ' + $type) }
    }
}

function Invoke-CopyFileSetting($S) {
    try {
        $rel = ([string]$S.From) -replace '/', '\'
        $src = Join-Path $script:PayloadDir $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
            Write-Out ('    ! файл не найден в payload: ' + $S.From)
            return $false
        }
        $dest = Expand-Vars ([string]$S.To)
        $dir = Split-Path -Parent $dest
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $backup = $true
        if ($S.ContainsKey('Backup')) { $backup = [bool]$S.Backup }
        if ($backup -and (Test-Path -LiteralPath $dest -PathType Leaf)) {
            $bak = $dest + '.backup'
            if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $dest -Destination $bak -Force }
        }
        Copy-Item -LiteralPath $src -Destination $dest -Force
        Write-Out ('    + файл: ' + $dest)
        return $true
    } catch {
        Write-Out ('    ! ошибка копирования ' + $S.From + ': ' + $_.Exception.Message)
        return $false
    }
}

function Invoke-RegSetting($S) {
    try {
        $path = Expand-Vars ([string]$S.Path)
        if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force | Out-Null }

        $name = '(default)'
        if ($S.ContainsKey('Name') -and ([string]$S.Name).Length -gt 0) { $name = [string]$S.Name }

        $kind = 'String'
        if ($S.ContainsKey('Kind') -and $S.Kind) { $kind = [string]$S.Kind }

        $value = $S.Value
        switch ($kind) {
            'DWord'        { $value = [int]$value;  $kind = 'DWord' }
            'QWord'        { $value = [long]$value; $kind = 'QWord' }
            'String'       { $value = [string]$value; $kind = 'String' }
            'ExpandString' { $value = [string]$value; $kind = 'ExpandString' }
            'MultiString'  { $value = [string[]]@($value); $kind = 'MultiString' }
            default        { throw ('неизвестный Kind: ' + $kind) }
        }

        New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $kind -Force | Out-Null
        $shown = $value
        if ($shown -is [array]) { $shown = ($shown -join ', ') }
        $shownName = $name
        if ($shownName -eq '(default)') { $shownName = '(по умолчанию)' }
        Write-Out ('    + реестр: ' + $path + ' [' + $shownName + '] = ' + $shown)
        return $true
    } catch {
        Write-Out ('    ! ошибка реестра (' + $S.Path + '): ' + $_.Exception.Message)
        return $false
    }
}

function Invoke-RunSetting($S) {
    try {
        $exe = Expand-Vars ([string]$S.File)
        $argStr = ''
        if ($S.ContainsKey('Args') -and $S.Args) { $argStr = Expand-Vars ([string]$S.Args) }
        if ($argStr) {
            $p = Start-Process -FilePath $exe -ArgumentList $argStr -WindowStyle Hidden -PassThru -Wait
        } else {
            $p = Start-Process -FilePath $exe -WindowStyle Hidden -PassThru -Wait
        }
        if ($p.ExitCode -ne 0) {
            Write-Out ('    ! команда вернула код ' + $p.ExitCode + ': ' + $exe + $(if ($argStr) { ' ' + $argStr } else { '' }))
            return $false
        }
        Write-Out ('    + выполнено: ' + $exe + $(if ($argStr) { ' ' + $argStr } else { '' }))
        return $true
    } catch {
        Write-Out ('    ! ошибка запуска (' + $S.File + '): ' + $_.Exception.Message)
        return $false
    }
}

# --- шрифты ---

function Register-SessionFont([string]$FontPath) {
    try {
        if (-not ('WinSetup.NativeMethods' -as [type])) {
            Add-Type -Namespace 'WinSetup' -Name 'NativeMethods' -MemberDefinition @'
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int AddFontResourceEx(string lpszFilename, uint fl, IntPtr pdv);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);
'@
        }
        [void][WinSetup.NativeMethods]::AddFontResourceEx($FontPath, 0, [IntPtr]::Zero)
        $res = [IntPtr]::Zero
        [void][WinSetup.NativeMethods]::SendMessageTimeout([IntPtr]0xffff, 0x001D, [IntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$res)
    } catch { }
}

function Invoke-InstallFontSetting($S) {
    try {
        $rel = ([string]$S.From) -replace '/', '\'
        $src = Join-Path $script:PayloadDir $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
            Write-Out ('    ! файл шрифта не найден в payload: ' + $S.From)
            return $false
        }
        if (-not (Test-Path -LiteralPath $script:FontsDir)) { New-Item -ItemType Directory -Path $script:FontsDir -Force | Out-Null }
        $dest = Join-Path $script:FontsDir (Split-Path -Leaf $src)
        # уже загруженный в сессию шрифт Windows держит открытым — не перезаписываем идентичный файл
        $same = $false
        if (Test-Path -LiteralPath $dest -PathType Leaf) {
            $srcLen = (Get-Item -LiteralPath $src).Length
            $dstLen = (Get-Item -LiteralPath $dest).Length
            if ($srcLen -eq $dstLen) {
                try {
                    $same = ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash)
                } catch {
                    $same = $true   # файл заблокирован, но размер совпадает — считаем, что шрифт уже на месте
                }
            }
        }
        if (-not $same) { Copy-Item -LiteralPath $src -Destination $dest -Force }
        if (-not (Test-Path -LiteralPath $script:FontsRegPath)) { New-Item -Path $script:FontsRegPath -Force | Out-Null }
        New-ItemProperty -LiteralPath $script:FontsRegPath -Name ([string]$S.Name) -Value $dest -PropertyType String -Force | Out-Null
        Register-SessionFont $dest
        Write-Out ('    + шрифт: ' + [string]$S.Name + ' -> ' + $dest)
        return $true
    } catch {
        Write-Out ('    ! ошибка установки шрифта ' + $S.From + ': ' + $_.Exception.Message)
        return $false
    }
}

# --- расширения VSCodium ---

function Find-VscodeCli([string]$Preferred) {
    if ($Preferred) {
        if (Test-Path -LiteralPath $Preferred -PathType Leaf) { return $Preferred }
        $pc = Get-Command $Preferred -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pc) { return $pc.Source }
    }
    $roots = @()
    $pf = [Environment]::GetFolderPath('ProgramFiles')
    if ($pf) { $roots += (Join-Path $pf 'VSCodium\bin') }
    $pf86 = [Environment]::GetFolderPath('ProgramFilesX86')
    if ($pf86) { $roots += (Join-Path $pf86 'VSCodium\bin') }
    if ($env:LOCALAPPDATA) {
        $roots += (Join-Path $env:LOCALAPPDATA 'Programs\VSCodium\bin')
        $roots += (Join-Path $env:LOCALAPPDATA 'VSCodium\bin')
    }
    foreach ($r in $roots) {
        foreach ($n in @('codium.cmd', 'codium.exe')) {
            $p = Join-Path $r $n
            if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
        }
    }
    foreach ($n in @('codium.cmd', 'codium.exe', 'codium')) {
        $cmd = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
    }
    foreach ($k in @('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        try {
            $u = @(Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'VSCodium*' -and $_.InstallLocation } | Select-Object -First 1)
            if ($u.Count -gt 0) {
                foreach ($n in @('codium.cmd', 'codium.exe')) {
                    $p = Join-Path ($u[0].InstallLocation) ('bin\' + $n)
                    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
                }
            }
        } catch { }
    }
    return $null
}

function Invoke-VscodeExtensionsSetting($S) {
    try {
        $preferred = ''
        if ($S.ContainsKey('Cli') -and $S.Cli) { $preferred = [string]$S.Cli }
        $cli = Find-VscodeCli $preferred
        if (-not $cli) {
            Write-Out '    ! не найден codium.cmd — расширения VSCodium установить нечем'
            return $false
        }
        $ids = @()
        if ($S.ContainsKey('Ids') -and $S.Ids) { $ids = @($S.Ids | ForEach-Object { [string]$_ }) }
        $vsix = @()
        if ($S.ContainsKey('Vsix') -and $S.Vsix) { $vsix = @($S.Vsix) }

        Write-Out ('    CLI VSCodium: ' + $cli)
        $installed = @()
        try {
            $installed = @(& $cli '--list-extensions' 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -match '^[A-Za-z0-9][\w.-]*\.[A-Za-z0-9][\w.-]*$' })
        } catch { }
        $have = @{}
        foreach ($x in $installed) { $have[$x.ToLowerInvariant()] = $true }

        $okCount = 0
        $skipCount = 0
        $failed = @()
        foreach ($id in $ids) {
            if ($have.ContainsKey($id.ToLowerInvariant())) { $skipCount++; continue }
            $done = $false
            $lastLine = ''
            for ($attempt = 1; $attempt -le 2 -and -not $done; $attempt++) {
                $out = @(& $cli '--install-extension' $id 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
                $code = $LASTEXITCODE
                if ($out.Count -gt 0) { $lastLine = $out[$out.Count - 1] }
                if ($code -eq 0) { $done = $true }
                elseif ($attempt -lt 2) { Start-Sleep -Seconds 2 }
            }
            if ($done) { $okCount++; Write-Out ('    + расширение: ' + $id) }
            else { $failed += $id; Write-Out ('    ! не удалось поставить расширение ' + $id + $(if ($lastLine) { ' — ' + $lastLine } else { '' })) }
        }
        foreach ($v in $vsix) {
            $rel = ([string]$v.From) -replace '/', '\'
            $extId = [string]$v.Id
            if ($extId -and $have.ContainsKey($extId.ToLowerInvariant())) { $skipCount++; continue }
            $path = Join-Path $script:PayloadDir $rel
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                $failed += $rel
                Write-Out ('    ! VSIX не найден в payload: ' + $rel)
                continue
            }
            $out = @(& $cli '--install-extension' $path '--force' 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
            $code = $LASTEXITCODE
            if ($code -eq 0) { $okCount++; Write-Out ('    + расширение из VSIX: ' + $extId) }
            else {
                $lastLine = ''
                if ($out.Count -gt 0) { $lastLine = $out[$out.Count - 1] }
                $failed += $extId
                Write-Out ('    ! не удалось поставить VSIX ' + $extId + $(if ($lastLine) { ' — ' + $lastLine } else { '' }))
            }
        }
        Write-Out ('    расширения VSCodium: поставлено ' + $okCount + ', уже были ' + $skipCount + ', ошибок ' + $failed.Count)
        return ($failed.Count -eq 0)
    } catch {
        Write-Out ('    ! ошибка установки расширений VSCodium: ' + $_.Exception.Message)
        return $false
    }
}

# --- профиль Firefox ---

function Get-IniSectionName([string]$Line) {
    $m = [regex]::Match($Line, '^\s*\[(.+?)\]\s*$')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Get-FirefoxProfilesFromLines([string[]]$Lines) {
    $result = New-Object System.Collections.Generic.List[object]
    $all = @($Lines) + @('')
    $cur = $null
    $name = $null
    $path = $null
    $rel = $null
    foreach ($line in $all) {
        $sec = Get-IniSectionName $line
        if ($sec -or $line.Trim().Length -eq 0) {
            if ($cur -and ($cur -match '^Profile\d+$') -and $path) {
                $result.Add([pscustomobject]@{ Section = $cur; Name = [string]$name; Path = [string]$path; IsRelative = ($rel -ne '0') })
            }
            $cur = $sec
            $name = $null
            $path = $null
            $rel = $null
            continue
        }
        if ($cur -and $line -match '^\s*([^=;#]+?)\s*=\s*(.*?)\s*$') {
            switch ($Matches[1]) {
                'Name'       { $name = $Matches[2] }
                'Path'       { $path = $Matches[2] }
                'IsRelative' { $rel = $Matches[2] }
            }
        }
    }
    return $result.ToArray()
}

function Get-MaxProfileIndex([string[]]$Lines) {
    $max = -1
    foreach ($line in @($Lines)) {
        $m = [regex]::Match($line, '^\s*\[Profile(\d+)\]\s*$')
        if ($m.Success) {
            $n = [int]$m.Groups[1].Value
            if ($n -gt $max) { $max = $n }
        }
    }
    return $max
}

function Resolve-FirefoxProfileDir([string]$FxRoot, $P) {
    $rel = ([string]$P.Path) -replace '/', '\'
    if ($P.IsRelative) { return (Join-Path $FxRoot $rel) }
    return $rel
}

function Get-FirefoxExe {
    $candidates = @()
    $pf = [Environment]::GetFolderPath('ProgramFiles')
    if ($pf) { $candidates += (Join-Path $pf 'Mozilla Firefox\firefox.exe') }
    $pf86 = [Environment]::GetFolderPath('ProgramFilesX86')
    if ($pf86) { $candidates += (Join-Path $pf86 'Mozilla Firefox\firefox.exe') }
    try {
        $cmd = Get-Command 'firefox.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $candidates += $cmd.Source }
    } catch { }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    return $null
}

function New-FirefoxProfileShortcut {
    param([string]$FirefoxExe, [string]$ProfileName, [string]$ShortcutName)
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if (-not $desktop) { return $false }
        $lnkPath = Join-Path $desktop ($ShortcutName + '.lnk')
        $shell = New-Object -ComObject WScript.Shell
        $lnk = $shell.CreateShortcut($lnkPath)
        $lnk.TargetPath = $FirefoxExe
        $lnk.Arguments = '-P "' + $ProfileName + '" -no-remote'
        $lnk.WorkingDirectory = Split-Path -Parent $FirefoxExe
        $lnk.IconLocation = $FirefoxExe + ',0'
        $lnk.Description = 'Mozilla Firefox — профиль ' + $ProfileName
        $lnk.Save()
        return $true
    } catch {
        return $false
    }
}

function Invoke-FirefoxProfileSetting($S) {
    try {
        $profName = 'WinSetup'
        if ($S.ContainsKey('Name') -and $S.Name) { $profName = [string]$S.Name }
        $relSource = 'Firefox\profile'
        if ($S.ContainsKey('Source') -and $S.Source) { $relSource = [string]$S.Source }
        $shortcutName = 'Firefox (' + $profName + ')'
        if ($S.ContainsKey('ShortcutName') -and $S.ShortcutName) { $shortcutName = [string]$S.ShortcutName }
        $installHash = '308046B0AF4A39CB'
        if ($S.ContainsKey('InstallHash') -and $S.InstallHash) { $installHash = [string]$S.InstallHash }

        $srcDir = Join-Path $script:PayloadDir (($relSource -replace '/', '\'))
        if (-not (Test-Path -LiteralPath $srcDir -PathType Container)) {
            Write-Out ('    ! нет папки профиля в payload: ' + $relSource)
            return $false
        }

        $fxRoot = Join-Path $env:APPDATA 'Mozilla\Firefox'
        $profilesDir = Join-Path $fxRoot 'Profiles'
        $iniPath = Join-Path $fxRoot 'profiles.ini'
        if (-not (Test-Path -LiteralPath $profilesDir)) { New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null }

        $iniLines = @()
        if (Test-Path -LiteralPath $iniPath) { $iniLines = @(Get-Content -LiteralPath $iniPath -Encoding UTF8) }
        $profiles = @(Get-FirefoxProfilesFromLines $iniLines)
        $valid = @($profiles | Where-Object {
            $d = Resolve-FirefoxProfileDir $fxRoot $_
            $d -and (Test-Path -LiteralPath $d -PathType Container)
        })
        $existing = @($valid | Where-Object { $_.Name -ieq $profName }) | Select-Object -First 1
        $firefoxExe = Get-FirefoxExe

        if ($existing) {
            Write-Out ('    = профиль Firefox "' + $profName + '" уже существует — оставляю как есть')
            if ($valid.Count -gt 1 -and $firefoxExe) {
                if (New-FirefoxProfileShortcut -FirefoxExe $firefoxExe -ProfileName $profName -ShortcutName $shortcutName) {
                    Write-Out ('    + ярлык на рабочем столе: ' + $shortcutName)
                }
            }
            return $true
        }

        $fresh = ($valid.Count -eq 0)
        $chars = 'abcdefghijklmnopqrstuvwxyz0123456789'
        $rand = -join (1..8 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
        $folderName = $rand + '.' + $profName
        $profileDir = Join-Path $profilesDir $folderName

        if ($fresh) {
            Write-Out ('    создаю профиль Firefox "' + $profName + '" (основной: других профилей ещё нет)')
        } else {
            Write-Out ('    создаю второй профиль Firefox "' + $profName + '" (существующие профили не трогаю)')
        }
        New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
        $rc = Invoke-RobocopyHidden $srcDir $profileDir '/R:1' '/W:1'
        if ($rc -ge 8) {
            Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
            Write-Out ('    ! robocopy не смог скопировать профиль (код ' + $rc + ')')
            return $false
        }
        Write-Out ('    + файлы профиля скопированы: ' + $profileDir)

        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        if ($fresh) {
            if (Test-Path -LiteralPath $iniPath) { Copy-Item -LiteralPath $iniPath -Destination ($iniPath + '.winsetup-backup') -Force }
            $iniText = @(
                '[General]'
                'StartWithLastProfile=1'
                'Version=2'
                ''
                ('[Install' + $installHash + ']')
                ('Default=Profiles/' + $folderName)
                'Locked=1'
                ''
                '[Profile0]'
                ('Name=' + $profName)
                'IsRelative=1'
                ('Path=Profiles/' + $folderName)
                'Default=1'
                ''
            ) -join "`r`n"
            [IO.File]::WriteAllText($iniPath, $iniText, $utf8NoBom)

            $installsPath = Join-Path $fxRoot 'installs.ini'
            if (Test-Path -LiteralPath $installsPath) { Copy-Item -LiteralPath $installsPath -Destination ($installsPath + '.winsetup-backup') -Force }
            $instText = @(('[' + $installHash + ']'), ('Default=Profiles/' + $folderName), 'Locked=1', '') -join "`r`n"
            [IO.File]::WriteAllText($installsPath, $instText, $utf8NoBom)
            Write-Out '    + профиль прописан как основной (Firefox будет запускаться с ним по умолчанию)'
        } else {
            $bak = $iniPath + '.winsetup-backup'
            if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $iniPath -Destination $bak -Force }
            $maxIdx = Get-MaxProfileIndex $iniLines
            $text = [IO.File]::ReadAllText($iniPath)
            if ($text.Length -gt 0) {
                if (-not $text.EndsWith("`n")) { $text += "`r`n" }
                $text += "`r`n"
            }
            $text += ('[Profile' + ($maxIdx + 1) + ']') + "`r`n" + ('Name=' + $profName) + "`r`n" + 'IsRelative=1' + "`r`n" + ('Path=Profiles/' + $folderName) + "`r`n"
            [IO.File]::WriteAllText($iniPath, $text, $utf8NoBom)
            Write-Out '    + профиль добавлен в profiles.ini (профиль по умолчанию не изменён)'

            if ($firefoxExe) {
                if (New-FirefoxProfileShortcut -FirefoxExe $firefoxExe -ProfileName $profName -ShortcutName $shortcutName) {
                    Write-Out ('    + ярлык на рабочем столе: "' + $shortcutName + '"  (firefox.exe -P "' + $profName + '" -no-remote)')
                } else {
                    Write-Out '    ! не удалось создать ярлык на рабочем столе'
                }
            } else {
                Write-Out '    ! firefox.exe не найден — ярлык не создан (профиль доступен через firefox.exe -P)'
            }
        }
        return $true
    } catch {
        Write-Out ('    ! ошибка настройки профиля Firefox: ' + $_.Exception.Message)
        return $false
    }
}

# --- SpotX ---

function Invoke-SpotXSetting($S) {
    try {
        $spotArgs = @()
        if ($S.ContainsKey('Args') -and $S.Args) { $spotArgs = @($S.Args | ForEach-Object { [string]$_ }) }

        $procs = @(Get-Process -Name $script:SpotXProcessName -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            Write-Out ('    закрываю запущенный Spotify (' + $procs.Count + ' проц.)...')
            foreach ($p in $procs) { try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { } }
            Start-Sleep -Milliseconds 2000
        }

        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        # аргументы вставляются в команду как отдельные токены (иначе & $sb $str передаст одну строку)
        $argTokens = ($spotArgs | ForEach-Object {
            if ($_ -match '^[A-Za-z0-9_.:/\\-]+$') { $_ } else { "'" + ($_ -replace "'", "''") + "'" }
        }) -join ' '
        $u = ($script:SpotXScriptUrl -replace "'", "''")
        $m = ($script:SpotXMirrorUrl -replace "'", "''")
        $cmd = "[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding(`$false); " +
               "`$OutputEncoding = New-Object System.Text.UTF8Encoding(`$false); " +
               "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; " +
               "`$u='$u'; `$m='$m'; " +
               "try { `$s = (iwr -useb `$u).Content } catch { `$s = (iwr -useb `$m).Content }; " +
               "if (`$s -is [byte[]]) { `$s = [Text.Encoding]::UTF8.GetString(`$s) } else { `$s = [string]`$s }; " +
               "& ([scriptblock]::Create(`$s)) $argTokens"

        Write-Out '    запускаю SpotX (официальный скрипт SpotX-Official/SpotX с GitHub)...'
        $all = New-Object System.Collections.Generic.List[string]
        & $ps -NoProfile -ExecutionPolicy Bypass -Command $cmd 2>&1 | ForEach-Object {
            $line = [string]$_
            $line = $line -replace ($script:AnsiEsc + '\[[0-9;?]*[ -/]*[@-~]'), ''
            $line = $line.TrimEnd("`r")
            $line = $line.TrimEnd()
            if ($line.Length -gt 0) {
                $all.Add($line)
                Write-WingetLine ('      ' + $line)
            }
        }
        $code = $LASTEXITCODE
        $text = ($all -join "`n")
        $stopped = ($text -match 'Script is stopped|крипт остановлен')
        $done = ($text -match 'installation completed|Установка завершена')
        if ($code -ne 0 -or $stopped -or -not $done) {
            Write-Out ('    ! SpotX не завершил установку (код выхода ' + $code + ')')
            return $false
        }
        Write-Out '    + SpotX применён к Spotify'
        return $true
    } catch {
        Write-Out ('    ! ошибка запуска SpotX: ' + $_.Exception.Message)
        return $false
    }
}

function Invoke-Setting($S) {
    $type = ''
    if ($S.ContainsKey('Type')) { $type = [string]$S.Type }
    switch ($type) {
        'CopyFile'         { return (Invoke-CopyFileSetting $S) }
        'RegSet'           { return (Invoke-RegSetting $S) }
        'Run'              { return (Invoke-RunSetting $S) }
        'InstallFont'      { return (Invoke-InstallFontSetting $S) }
        'VscodeExtensions' { return (Invoke-VscodeExtensionsSetting $S) }
        'FirefoxProfile'   { return (Invoke-FirefoxProfileSetting $S) }
        'SpotX'            { return (Invoke-SpotXSetting $S) }
        default            { Write-Out ('    ! неизвестный тип настройки: ' + $type); return $false }
    }
}

# =====================================================================
#  ЗАПУСК
# =====================================================================

if ($Help) { Show-Help; exit 0 }

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

$preset = Get-Preset
try { $Host.UI.RawUI.WindowTitle = 'WinSetup — ' + $preset.Title } catch { }
$apps = @($preset.Apps)

if ($Only) {
    $filtered = @()
    foreach ($a in $apps) {
        if (([string]$a.Name).IndexOf($Only, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            ($a.ContainsKey('Id') -and ([string]$a.Id).IndexOf($Only, [StringComparison]::OrdinalIgnoreCase) -ge 0)) {
            $filtered += $a
        }
    }
    if ($filtered.Count -eq 0) {
        Write-Host ('В пресете нет программы, подходящей под "' + $Only + '".') -ForegroundColor Red
        exit 2
    }
    $apps = $filtered
}

if ($List) { Show-List $preset $apps; exit 0 }

# Без прав администратора установка, скорее всего, упадёт на UAC-запросах установщиков —
# перезапускаем себя через UAC (только для реальной установки; -List/-DryRun работают без админа).
if (-not $DryRun -and -not (Test-Admin)) {
    Write-Host 'Для установки нужны права администратора. Запрашиваю UAC...' -ForegroundColor Yellow
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    if ($Only) { $argList += @('-Only', ('"' + $Only + '"')) }
    if ($NoSettings) { $argList += '-NoSettings' }
    if ($NoPause) { $argList += '-NoPause' }
    $argList += '-Yes'   # запуск уже подтверждён самим фактом запуска + UAC
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList | Out-Null
        exit 0
    } catch {
        Write-Host 'Не удалось получить права администратора (UAC отменён?).' -ForegroundColor Red
        exit 1
    }
}

Initialize-Log
Show-Banner $preset

if ($DryRun)    { Write-Colored 'РЕЖИМ -DryRun: ничего не устанавливается и не меняется.' Cyan }
if ($NoSettings) { Write-Colored 'РЕЖИМ -NoSettings: настройки применяться не будут.' Cyan }

$script:Winget = Find-Winget
$wv = $null
if ($script:Winget) { $wv = Invoke-WingetCapture @('--version') }
if (-not $script:Winget -or -not $wv -or $wv.ExitCode -ne 0 -or -not $wv.Output.Trim()) {
    $detail = ''
    if ($wv) { $detail = Get-FirstNonEmptyLine $wv.Output }
    Write-Colored ('ОШИБКА: winget недоступен (' + $detail + ').') Red
    Write-Colored 'Поставь «App Installer» из Microsoft Store (id 9NBLGGH4NNS1) или обнови Windows.' Red
    Complete-Script 2
}
Write-Out ('winget: ' + (Get-FirstNonEmptyLine $wv.Output))
Write-Out ''

Write-Out ('План (' + $apps.Count + '):')
for ($i = 0; $i -lt $apps.Count; $i++) {
    $a = $apps[$i]
    $extra = ''
    if (-not $NoSettings -and $a.ContainsKey('Settings') -and @($a.Settings).Count -gt 0) {
        $extra = '  [настроек: ' + @($a.Settings).Count + ']'
    }
    Write-Out ('  ' + ($i + 1).ToString().PadLeft(2) + '. ' + $a.Name + '  ' + (Get-AppTag $a) + $extra)
}
Write-Out ''

if (-not $DryRun -and -not $Yes -and -not [Console]::IsInputRedirected) {
    [Console]::Write('Нажми Enter, чтобы начать установку (Ctrl+C — отмена)... ')
    [void][Console]::ReadLine()
    Write-Out ''
}

$installedOk      = 0
$alreadyInstalled = 0
$installFailed    = 0
$settingsOk       = 0
$settingsFailed   = 0
$Problems         = @()

$sw = [System.Diagnostics.Stopwatch]::StartNew()

for ($i = 0; $i -lt $apps.Count; $i++) {
    $app = $apps[$i]
    Write-Out '------------------------------------------------------------'
    Write-Colored ('[' + ($i + 1) + '/' + $apps.Count + '] ' + $app.Name + '  ' + (Get-AppTag $app)) White

    $hasWinget = ($app.ContainsKey('Id') -and [string]$app.Id)
    $settings = @()
    if ($app.ContainsKey('Settings') -and $app.Settings) { $settings = @($app.Settings) }
    $extraArgs = @()
    if ($app.ContainsKey('ExtraArgs') -and $app.ExtraArgs) { $extraArgs = @($app.ExtraArgs) }
    $installArgs = @()
    if ($hasWinget) {
        $installArgs = @('install', '--id', [string]$app.Id, '-e', '--source', 'winget',
                         '--accept-package-agreements', '--accept-source-agreements',
                         '--silent', '--disable-interactivity') + $extraArgs
    }

    if ($DryRun) {
        if ($hasWinget) {
            Write-Out ('  winget ' + (Format-Args $installArgs))
        } else {
            $note = ''
            if ($app.ContainsKey('Note') -and $app.Note) { $note = ' — ' + [string]$app.Note }
            Write-Out ('  локальная установка (скрипт пресета): ' + $app.Name + $note)
        }
        if (-not $NoSettings) {
            foreach ($s in $settings) { Write-Out ('  настройка: ' + (Get-SettingDescription $s)) }
        }
        continue
    }

    $installed = $false
    if ($app.ContainsKey('Check') -and $app.Check) {
        try { $installed = [bool](& $app.Check) }
        catch {
            Write-Out ('  ! ошибка проверки установки: ' + $_.Exception.Message)
            $installed = $false
        }
    } elseif ($hasWinget) {
        $installed = Test-Installed ([string]$app.Id)
    }

    $installedNow = $false

    if ($installed) {
        $alreadyInstalled++
        Write-Colored '  = уже установлено — установку пропускаю' DarkYellow
    } elseif ($hasWinget) {
        Write-Out ('  winget ' + (Format-Args $installArgs))
        $code = Invoke-WingetInstall $installArgs
        if ($code -eq 0 -or (Test-Installed ([string]$app.Id))) {
            $installedNow = $true
            $installedOk++
            Write-Colored '  + установлено' Green
        } else {
            $installFailed++
            $Problems += ([string]$app.Name + ' (' + $app.Id + '): winget завершился с кодом ' + $code)
            Write-Colored ('  ! НЕ удалось установить (код ' + $code + ')') Red
            continue
        }
    } else {
        if (-not ($app.ContainsKey('Install') -and $app.Install)) {
            $installFailed++
            $Problems += ([string]$app.Name + ': в пресете нет ни Id winget, ни Install')
            Write-Colored '  ! НЕ удалось установить: в пресете нет ни Id winget, ни Install' Red
            continue
        }
        $ok = $false
        try { $ok = [bool](& $app.Install) }
        catch { Write-Out ('  ! исключение при установке: ' + $_.Exception.Message); $ok = $false }
        if ($ok) {
            $installedNow = $true
            $installedOk++
            Write-Colored '  + установлено' Green
        } else {
            $installFailed++
            $Problems += ([string]$app.Name + ': локальная установка не удалась')
            Write-Colored '  ! НЕ удалось установить' Red
            continue
        }
    }

    if (-not $NoSettings -and $settings.Count -gt 0 -and ($installed -or $installedNow)) {
        Write-Out ('  Применяю настройки (' + $settings.Count + '):')
        foreach ($s in $settings) {
            $ok = $false
            try { $ok = Invoke-Setting $s }
            catch { Write-Out ('    ! исключение: ' + $_.Exception.Message); $ok = $false }
            if ($ok) {
                $settingsOk++
            } else {
                $settingsFailed++
                $Problems += ([string]$app.Name + ' — настройка не применена: ' + (Get-SettingDescription $s))
            }
        }
    }
}

$sw.Stop()
Write-Out ''
Write-Out '============================================================'
Write-Out 'ИТОГО'
Write-Out ('  Установлено:              ' + $installedOk)
Write-Out ('  Уже были установлены:     ' + $alreadyInstalled)
Write-Out ('  Ошибок установки:         ' + $installFailed)
Write-Out ('  Настроек применено:       ' + $settingsOk)
Write-Out ('  Ошибок настроек:          ' + $settingsFailed)
Write-Out ('  Время:                    ' + (Format-Duration $sw.Elapsed))
if ($script:LogPath) { Write-Out ('  Лог:                      ' + $script:LogPath) }

if ($Problems.Count -gt 0) {
    Write-Out ''
    Write-Colored 'ПРОБЛЕМЫ:' Red
    foreach ($p in $Problems) { Write-Colored ('  - ' + $p) Red }
} elseif (-not $DryRun -and $apps.Count -gt 0) {
    Write-Out ''
    Write-Colored 'Всё готово, ошибок нет.' Green
}

$failed = ($installFailed -gt 0 -or $settingsFailed -gt 0)
if (-not $DryRun) {
    if ($failed) { Write-Colored 'Завершено с ошибками.' Red }
    else         { Write-Colored 'Завершено успешно.' Green }
}

if ($DryRun) { Complete-Script 0 }
if ($failed) { Complete-Script 1 }
Complete-Script 0
