# QuickShellUA

**Модульная оболочка рабочего стола для Hyprland / Wayland на QML и Quickshell.**

QuickShellUA объединяет верхнюю панель, Dashboard, Control Center, обзор рабочих столов, уведомления, Clipboard Manager, Command Palette, MPRIS-плеер, системный монитор, локальный AI-интерфейс и desktop-виджеты в одном экземпляре Quickshell. Интерфейс преимущественно на украинском языке; проект рассчитан на Hyprland и не является универсальным окружением для X11, GNOME или KDE.

> **Статус:** публичный preview-релиз. Часть функций находится в разработке, а совместимость проверена не на всех конфигурациях оборудования и Hyprland. Лицензия проекта пока не определена — см. раздел [Лицензирование](#лицензирование-и-авторство).

![QuickShellUA — Dashboard поверх рабочего стола](assets/screenshots/dashboard.jpg)

## Возможности

- **Top Bar** с модулями Workspaces, Active Window, Clock, Wi-Fi, Bluetooth, Volume, Notifications, System Tray, MPRIS и AI.
- **Конструктор панели:** зоны left/center/right, положение top/bottom/left/right, отступы, автоскрытие, размеры и отображение модулей.
- **Dashboard:** быстрые действия, громкость, яркость, DND, календарь, мониторинг и переход в настройки.
- **Control Center:** Overview, System Monitor, Appearance, Panel, Media Player, Notifications, Monitors, Widgets и Animations.
- **Темы:** Colorif, градиентные темы, пользовательская библиотека тем и цветовые пресеты.
- **Уведомления:** DBus-сервер `org.freedesktop.Notifications`, история, DND, тосты и действия уведомлений.
- **Command Palette:** приложения, действия оболочки, настройки, окна и рабочие столы.
- **Clipboard Manager:** просмотр, поиск, копирование и удаление истории `cliphist`.
- **Desktop-виджеты:** часы, календарь, погода, системный монитор, сеть, батарея, диски, uptime, обзор рабочих столов, Pomodoro, заметки, задачи, аудио-визуализатор и быстрый запуск.
- **MPRIS:** управление плеером, прогресс, обложка, локальные и онлайн-тексты песен по запросу.
- **System Monitor:** CPU, RAM, диски, сеть, процессы; NVIDIA, AMD и Intel GPU в пределах доступной телеметрии.
- **Local AI:** интеграция с локальным OpenAI-совместимым сервером LM Studio.

## Галерея

| Библиотека тем | Цветовые темы |
|---|---|
| ![Библиотека тем QuickShellUA](assets/screenshots/theme-library.jpg) | ![Цветовые темы QuickShellUA](assets/screenshots/color-themes.jpg) |

## Демонстрация

[![Смотреть демонстрацию QuickShellUA](assets/screenshots/color-themes.jpg)](https://github.com/un11on/QuickShellUA/releases/download/demo-2026-12-18/quickshellua-demo.mp4)

**▶ [Открыть полную видеозапись (MP4, 1920×1080, 60 fps, ~2:18)](https://github.com/un11on/QuickShellUA/releases/download/demo-2026-12-18/quickshellua-demo.mp4)**

Оригинальная запись экрана опубликована как asset GitHub Release без перекодирования. Файл больше 100 МиБ, поэтому не хранится в Git-истории.

## Компоненты

### Top Bar и PanelController

Панель строится из логических зон `left`, `center`, `right` и пула отключённых модулей. Положение, толщина, отступы, радиусы, автоскрытие и состав модулей настраиваются в Control Center → Панель. `PanelController` хранит единое состояние геометрии и позиционирования всплывающих окон.

### Dashboard

Компактное окно под часами: Wi-Fi, Bluetooth, микрофон, DND, громкость, яркость, уведомления, календарь и системный монитор.

### Control Center

Полноценное окно настроек с боковым меню. Вкладки: Обзор, Мониторинг, Внешний вид, Панель, Медиаплеер, Уведомления, Дисплеи, Шпалери, Виджеты, Анимации, Про оболочку.

> **Шпалери — «У розробці».** Вкладка остаётся видимой, но вместо настроек показывает экран-заглушку. Исходники WallpaperPicker и WallpaperService сохранены для будущего включения.

### Workspace Overview

Полноэкранный обзор рабочих столов Hyprland с превью окон, переключением и переносом окон. Вызывается через IPC `workspaceoverview`.

### Notifications

Единый NotificationServer, история, DND, тосты с настройкой позиции/размера/длительности и действия уведомлений. Не запускайте одновременно другой notification daemon.

### Clipboard Manager

Работает поверх истории `cliphist`: поиск, фильтры, предпросмотр изображений, копирование и удаление записей. Требует `cliphist`, `wl-copy` и watcher-ов `wl-paste`.

### QuickLauncher и Command Palette

QuickLauncher — desktop-виджет со списком `.desktop`-приложений и избранным. Command Palette объединяет приложения, действия оболочки, настройки, окна и рабочие столы и вызывается через IPC `palette`.

### Local AI

Боковая панель отправляет запросы на OpenAI-совместимый endpoint (по умолчанию LM Studio на `127.0.0.1:1234`). Endpoint, имя модели и таймаут задаются в `settings.json` в секции `LocalAI`.

### Темы

Colorif, градиентные темы и библиотека готовых палитр. Цвета, прозрачность, фон, акценты и эффекты настраиваются без перезапуска оболочки.

### Управление мониторами

Просмотр выходов, режимов, масштаба, трансформации и позиции. Для классического `hyprland.conf` используется `hyprctl keyword monitor`, для Lua-конфигурации Hyprland — `hyprctl eval`. Кнопка Identify не реализована и скрыта. Перед применением изменений сохраняйте рабочую конфигурацию.

## Требования и совместимость

### Обязательные компоненты

| Компонент | Минимум / ориентир | Примечание |
|---|---|---|
| Linux + Wayland | — | Hyprland обязателен |
| Hyprland | 0.57 | Минимум определён по используемым API; не все версии проверены |
| Quickshell | 0.3.2 | Модули Io, Hyprland, Wayland, Widgets, Bluetooth, MPRIS, Notifications, Pipewire, SystemTray |
| Qt | 6.8+ | Проверено на Qt 6.12; QtQuick, Controls, Layouts, Dialogs, Effects, QtQml.Models |
| `hyprctl` | из Hyprland | Мониторы, рабочие столы |
| Bash, coreutils, grep, sed | — | Установка и интеграции |

### Необязательные компоненты

`nmcli`/NetworkManager, BlueZ/`bluetoothctl`, PipeWire + WirePlumber, `brightnessctl`, `cava`, `socat`, `cliphist`, `wl-copy`/`wl-paste`, `qmake6`/`qtpaths6`, `nvidia-smi`, Nerd Font, LM Studio, интернет для погоды и онлайн-текстов.

### Совместимость

| Конфигурация | Статус |
|---|---|
| CachyOS / Arch Linux | Установщик поддерживает; проверен на CachyOS |
| NVIDIA / AMD / Intel GPU | Код поддерживает; физически проверена только исходная конфигурация |
| Один и несколько мониторов | Логика есть; применение настроек требует проверки на целевом железе |
| Масштабирование 100–200% | Полностью не проверялось |
| Нет Wi-Fi / Bluetooth / микрофона | Предусмотрены fallback; требуется ручная проверка |
| Слабый ПК | Возможны высокий стартовый PSS и фоновая нагрузка |

## Установка

```sh
git clone https://github.com/un11on/QuickShellUA.git
cd QuickShellUA && ./install.sh
```

По умолчанию файлы устанавливаются в `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell`. Root не требуется. Установщик проверяет `quickshell` и `hyprctl`, не устанавливает системные пакеты и поддерживает Arch Linux/CachyOS.

```sh
./install.sh --dry-run       # показать план
./install.sh --target DIR    # другой каталог
./install.sh --force         # заменить чужую конфигурацию с полным бэкапом
```

Перед обновлением создаётся копия в `${XDG_STATE_HOME:-$HOME/.local/state}/quickshellua/backups/install-*`. Пользовательские `settings.json`, `widgets.json`, `palette.json`, заметки, задачи и неизвестные файлы сохраняются.

### Запуск

```sh
quickshell -p ~/.config/quickshell/shell.qml
```

IPC:

```sh
quickshell ipc call dashboard toggle
quickshell ipc call clipboard toggle
quickshell ipc call palette toggle
quickshell ipc call workspaceoverview toggle
quickshell ipc call wallpaper toggle
```

### Автозапуск в Hyprland

Классический `hyprland.conf`:

```conf
exec-once = quickshell -p ~/.config/quickshell/shell.qml
```

Для Lua-конфигурации добавьте ту же команду штатным для вашей версии Hyprland способом.

Clipboard Manager требует watcher-ов:

```conf
exec-once = wl-paste --type text --watch cliphist store
exec-once = wl-paste --type image --watch cliphist store
```

## Обновление

```sh
git pull
./install.sh
```

Установщик заменит исходники, сохранит пользовательские данные и создаст резервную копию предыдущей версии.

## Удаление и восстановление

```sh
./uninstall.sh                 # удалить файлы QuickShellUA, сохранить настройки
./uninstall.sh --purge         # удалить также настройки и данные (ввести PURGE)
./uninstall.sh --restore latest
```

- Удаляются только файлы из `.quickshellua-manifest`; манифест также удаляется.
- Создаётся резервная копия в `.../quickshellua/backups/uninstall-*`.
- `--restore latest` восстанавливает последний `install-*` бэкап; текущий каталог сохраняется в `before-restore-*`.

## Известные ограничения

- Только Hyprland/Wayland; X11, GNOME, KDE и другие композиторы не поддерживаются.
- **Control Center → Шпалери временно показывает «У розробці».**
- Один notification daemon: QuickShellUA занимает `org.freedesktop.Notifications`.
- Identify мониторов скрыт; позиция/режимы требуют ручной проверки.
- GPU-метрики Intel/AMD/NVIDIA зависят от драйвера и sysfs и не проверены на всех поколениях.
- Интерфейс преимущественно на украинском языке.
- Для погоды используются Open-Meteo, для текстов — LRCLIB/lyrics.ovh (по запросу), для AI — указанный локальный endpoint.

## Roadmap

- Включить полноценный раздел «Шпалери» после завершения UI и проверки `hyprpaper`.
- Завершить проверку управления мониторами в классическом и Lua-режимах Hyprland.
- Улучшить ленивую загрузку тяжёлых окон и снизить стартовое потребление памяти.
- Расширить матрицу тестирования GPU, масштабирования и multi-monitor.
- Добавить реальные скриншоты всех основных разделов и автоматические проверки QML.
- Определить лицензию проекта.

## Лицензирование и авторство

**Автор:** [un11on](https://github.com/un11on).

**Лицензия проекта пока не определена.** Файл `LICENSE` намеренно отсутствует; до его добавления проект не следует называть полностью открытым (Open Source), а использование, изменение и распространение кода юридически не урегулированы. Анализ категорий материалов, рекомендации по выбору лицензии (MIT / Apache-2.0 / GPL-3.0-or-later) и сведения о сторонних компонентах — в [`docs/LICENSING.md`](docs/LICENSING.md).

Внешние runtime и утилиты (Quickshell, Qt 6, Hyprland, PipeWire, `hyprpaper`, `cliphist`, ImageMagick, LM Studio и др.) не входят в репозиторий и распространяются на условиях их собственных лицензий.
