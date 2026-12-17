# QuickShellUA

Оболочка рабочего стола для Hyprland на Wayland. Написана на QML и работает поверх Quickshell: верхняя панель, Dashboard, Control Center, уведомления, обзор рабочих столов, Clipboard Manager, Command Palette, MPRIS-плеер, системный монитор, локальный AI и desktop-виджеты в одном процессе Quickshell.

Проект рассчитан именно на Hyprland. На X11, GNOME, KDE и других композиторах он не работает. Интерфейс в основном украиноязычный.

Это preview-релиз: часть функций ещё дорабатывается, а совместимость проверена не на всех видеокартах, мониторах и версиях Hyprland. Лицензия пока не выбрана — подробности в разделе [Лицензия](#лицензия-и-автор).

![QuickShellUA: Dashboard поверх рабочего стола](assets/screenshots/dashboard.jpg)

## Что уже есть

- Верхняя панель с рабочими столами, активным окном, часами, Wi-Fi, Bluetooth, громкостью, уведомлениями, треем, MPRIS и кнопкой AI.
- Конструктор панели: три зоны, положение у любого края экрана, отступы, автоскрытие и настройка модулей.
- Dashboard: быстрые переключатели, громкость, яркость, DND, календарь, системный монитор и переход в настройки.
- Control Center с разделами Overview, System Monitor, Appearance, Panel, Media Player, Notifications, Monitors, Widgets и Animations.
- Colorif, градиентные темы, палитры и собственные темы.
- Уведомления через DBus с историей, DND, тостами и действиями.
- Command Palette и Clipboard Manager на базе `cliphist`.
- Desktop-виджеты: часы, календарь, погода, система, сеть, батарея, диски, uptime, обзор рабочих столов, Pomodoro, заметки, задачи, аудио-визуализатор и быстрый запуск.
- MPRIS-панель с обложкой, прогрессом и поиском текста песни по запросу.
- System Monitor: CPU, память, диски, сеть, процессы и телеметрия GPU в объёме, который отдаёт драйвер.
- Local AI: запросы к локальному OpenAI-совместимому серверу LM Studio.

## Скриншоты

| Библиотека тем | Цветовые темы |
| --- | --- |
| ![Библиотека тем](assets/screenshots/theme-library.jpg) | ![Цветовые темы](assets/screenshots/color-themes.jpg) |

## Демонстрация

[![Демонстрация QuickShellUA](assets/demo/quickshellua-demo-preview.gif)](https://github.com/un11on/QuickShellUA/releases/tag/demo-2026-12-18)

На превью показано переключение тем в Control Center. Полная запись лежит в GitHub Release: [quickshellua-demo.mp4](https://github.com/un11on/QuickShellUA/releases/download/demo-2026-12-18/quickshellua-demo.mp4) (1920×1080, 60 fps, около 2:18). Видео не перекодировалось и не хранится в Git — GitHub не принимает файлы больше 100 МиБ в обычную историю.

## Компоненты

### Верхняя панель и PanelController

Панель собирается из зон `left`, `center`, `right` и списка отключённых модулей. Положение, толщина, отступы, скругления, автоскрытие и состав настраиваются в Control Center → Панель. `PanelController` хранит общую геометрию панели и позиционирует всплывающие окна.

### Dashboard

Открывается по клику на часы. Внутри — Wi-Fi, Bluetooth, микрофон, DND, громкость, яркость, уведомления, календарь и мониторинг системы.

### Control Center

Отдельное окно настроек с боковым меню. Раздел «Шпалери» пока остаётся заглушкой «У розробці»: вкладка видна, но настройки обоев отключены. Исходники WallpaperPicker и WallpaperService сохранены и будут включены позже.

### Workspace Overview

Полноэкранный обзор рабочих столов Hyprland: превью окон, переключение столов и перенос окон. Открывается через IPC `workspaceoverview`.

### Уведомления

Один NotificationServer на `org.freedesktop.Notifications`, история, DND и всплывающие тосты. Параметры позиции, размера и длительности меняются в настройках. Другой notification daemon запускать одновременно нельзя.

### Clipboard Manager

Показывает историю `cliphist`, умеет искать, фильтровать, копировать и удалять записи, а также строить превью изображений. Нужны `cliphist`, `wl-copy` и watcher-ы `wl-paste`.

### QuickLauncher и Command Palette

QuickLauncher — виджет со списком `.desktop`-приложений и избранным. Command Palette ищет по приложениям, действиям оболочки, настройкам, окнам и рабочим столам; открывается через IPC `palette`.

### Local AI

Боковая панель отправляет запросы на OpenAI-совместимый endpoint. По умолчанию это LM Studio на `127.0.0.1:1234`. Адрес, модель и таймаут задаются в `settings.json` в секции `LocalAI`.

### Темы

Внешний вид настраивается без перезапуска: Colorif, градиенты, палитры, акценты, прозрачность и эффекты.

### Управление мониторами

Можно смотреть выходы, режимы, масштаб, поворот и позицию. Для классического `hyprland.conf` используется `hyprctl keyword monitor`, для Lua-конфигурации — `hyprctl eval`. Кнопка Identify не реализована и скрыта. Перед изменением настроек мониторов лучше сохранить рабочую конфигурацию.

## Требования и совместимость

Обязательно нужны Linux с Wayland, Hyprland (ориентир — 0.57), Quickshell 0.3.2 и новее, Qt 6.8+ (проверялось на Qt 6.12), `hyprctl`, а также базовые утилиты вроде bash, coreutils, grep и sed. Установщик проверяет наличие `quickshell` и `hyprctl`; пакеты сам не ставит.

Для отдельных функций понадобятся:

- `nmcli` / NetworkManager — для Wi-Fi;
- BlueZ и `bluetoothctl` — для Bluetooth;
- PipeWire и WirePlumber — для звука;
- `brightnessctl` — для изменения яркости;
- `cliphist`, `wl-copy`, `wl-paste` — для Clipboard Manager;
- `cava` — для аудио-визуализатора;
- `socat` — для live-обновлений виджета Overview;
- `qmake6` или `qtpaths6` — для определения AVIF;
- `nvidia-smi` — для NVIDIA-телеметрии (вызывается только при наличии NVIDIA);
- Nerd Font — для иконок;
- LM Studio — для Local AI;
- интернет — для погоды и онлайн-текстов песен.

Без любого из необязательных компонентов оболочка запускается, но соответствующая функция будет недоступна или покажет ошибку.

Совместимость:

- CachyOS и Arch Linux — установщик поддерживает, проверялся на CachyOS.
- NVIDIA, AMD и Intel GPU — код поддерживает телеметрию, но проверена только исходная конфигурация.
- Один и несколько мониторов — логика есть, применение настроек мониторов нужно проверять на конкретном железе.
- Масштабирование 100–200% — полностью не проверялось.
- Слабый ПК — возможны высокий расход памяти при старте и заметная фоновая нагрузка; профилирование не проводилось.

## Установка

```sh
git clone https://github.com/un11on/QuickShellUA.git
cd QuickShellUA
./install.sh
```

Скрипт ставит файлы в `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell` и не требует root. Перед обновлением существующей установки создаётся копия в `${XDG_STATE_HOME:-$HOME/.local/state}/quickshellua/backups/install-*`.

```sh
./install.sh --dry-run       # посмотреть план без изменений
./install.sh --target DIR    # установить в другой каталог
./install.sh --force         # заменить чужую конфигурацию, сохранив бэкап
```

`settings.json`, `widgets.json`, `palette.json`, заметки, задачи и остальные пользовательские файлы при обновлении сохраняются.

### Запуск

```sh
quickshell -p ~/.config/quickshell/shell.qml
```

IPC-команды:

```sh
quickshell ipc call dashboard toggle
quickshell ipc call clipboard toggle
quickshell ipc call palette toggle
quickshell ipc call workspaceoverview toggle
quickshell ipc call wallpaper toggle
```

### Автозапуск в Hyprland

Для `hyprland.conf`:

```conf
exec-once = quickshell -p ~/.config/quickshell/shell.qml
```

Для Lua-конфигурации Hyprland добавьте ту же команду способом, который поддерживает ваша версия.

Чтобы работал Clipboard Manager, нужны watcher-ы:

```conf
exec-once = wl-paste --type text --watch cliphist store
exec-once = wl-paste --type image --watch cliphist store
```

## Обновление

```sh
git pull
./install.sh
```

Установщик заменит файлы оболочки, сохранит пользовательские данные и сделает резервную копию старой версии.

## Удаление и восстановление

```sh
./uninstall.sh                 # удалить файлы QuickShellUA, настройки оставить
./uninstall.sh --purge         # удалить также настройки и данные (нужно ввести PURGE)
./uninstall.sh --restore latest
```

Удаляются только файлы из `.quickshellua-manifest`; сам манифест тоже удаляется. Перед удалением создаётся копия в `.../quickshellua/backups/uninstall-*`. Команда `--restore latest` возвращает последний `install-*` бэкап, а текущий каталог сохраняет в `before-restore-*`.

## Известные ограничения

- Только Hyprland и Wayland.
- Вкладка «Шпалери» в Control Center показывает «У розробці».
- NotificationServer может быть только один: QuickShellUA занимает `org.freedesktop.Notifications`.
- Кнопка Identify для мониторов скрыта; применение режимов и позиций нужно проверять вручную.
- Метрики Intel, AMD и NVIDIA зависят от драйвера и доступных файлов sysfs.
- Интерфейс в основном на украинском языке.
- Погода запрашивается у Open-Meteo, тексты песен — у LRCLIB и lyrics.ovh по запросу, AI-запросы уходят на указанный вами endpoint.

## Планы

- Доделать раздел «Шпалери» и проверить его с `hyprpaper`.
- Проверить управление мониторами на классическом `hyprland.conf` и на Lua-конфигурации.
- Сделать загрузку тяжёлых окон ленивой и снизить стартовый расход памяти.
- Расширить матрицу тестов: GPU, масштабирование, несколько мониторов.
- Добавить скриншоты остальных разделов и автоматические проверки QML.
- Определиться с лицензией.

## Лицензия и автор

Автор проекта — [un11on](https://github.com/un11on).

**Лицензия пока не определена.** Файла `LICENSE` в репозитории нет, поэтому называть проект полностью Open Source рано: условия использования, изменения и распространения кода юридически не закреплены. Варианты и разбор материалов лежат в [`docs/LICENSING.md`](docs/LICENSING.md).

Quickshell, Qt 6, Hyprland, PipeWire, `hyprpaper`, `cliphist`, ImageMagick, LM Studio и остальные внешние инструменты в репозиторий не входят и распространяются по своим лицензиям.
