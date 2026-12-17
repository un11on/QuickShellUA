# QuickShellUA

Оболонка робочого столу для Hyprland на Wayland. Написана на QML і працює поверх Quickshell: верхня панель, Dashboard, Control Center, сповіщення, огляд робочих столів, Clipboard Manager, Command Palette, MPRIS-плеєр, системний монітор, локальний AI та desktop-віджети в одному процесі Quickshell.

Проєкт розрахований саме на Hyprland. На X11, GNOME, KDE та інших композиторах він не працює. Інтерфейс переважно україномовний.

Це preview-реліз: частина функцій ще доопрацьовується, а сумісність перевірена не на всіх відеокартах, моніторах і версіях Hyprland. Ліцензію поки не обрано — деталі в розділі [Ліцензія](#ліцензія-та-автор).

![QuickShellUA: Dashboard поверх робочого столу](assets/screenshots/dashboard.jpg)

## Що вже є

- Верхня панель із робочими столами, активним вікном, годинником, Wi-Fi, Bluetooth, гучністю, сповіщеннями, треєм, MPRIS і кнопкою AI.
- Конструктор панелі: три зони, положення біля будь-якого краю екрана, відступи, автоприховування та налаштування модулів.
- Dashboard: швидкі перемикачі, гучність, яскравість, DND, календар, системний монітор і перехід до налаштувань.
- Control Center із розділами Overview, System Monitor, Appearance, Panel, Media Player, Notifications, Monitors, Widgets і Animations.
- Colorif, градієнтні теми, палітри та власні теми.
- Сповіщення через DBus з історією, DND, тостами та діями.
- Command Palette і Clipboard Manager на базі `cliphist`.
- Desktop-віджети: годинник, календар, погода, система, мережа, батарея, диски, uptime, огляд робочих столів, Pomodoro, нотатки, задачі, аудіовізуалізатор і швидкий запуск.
- MPRIS-панель із обкладинкою, прогресом і пошуком тексту пісні на запит.
- System Monitor: CPU, пам'ять, диски, мережа, процеси та телеметрія GPU в обсязі, який віддає драйвер.
- Local AI: запити до локального OpenAI-сумісного сервера LM Studio.

## Скриншоти

| Бібліотека тем | Кольорові теми |
| --- | --- |
| ![Бібліотека тем](assets/screenshots/theme-library.jpg) | ![Кольорові теми](assets/screenshots/color-themes.jpg) |

## Демонстрація

[![Демонстрація QuickShellUA](assets/demo/quickshellua-demo-preview.gif)](https://github.com/un11on/QuickShellUA/releases/tag/demo-2026-12-18)

На прев'ю показано перемикання тем у Control Center. Повний запис лежить у GitHub Release: [quickshellua-demo.mp4](https://github.com/un11on/QuickShellUA/releases/download/demo-2026-12-18/quickshellua-demo.mp4) (1920×1080, 60 fps, близько 2:18). Відео не перекодовувалося й не зберігається в Git — GitHub не приймає файли понад 100 МіБ у звичайну історію.

## Компоненти

### Верхня панель і PanelController

Панель збирається із зон `left`, `center`, `right` і списку вимкнених модулів. Положення, товщина, відступи, заокруглення, автоприховування та склад налаштовуються в Control Center → Панель. `PanelController` зберігає спільну геометрію панелі й позиціонує спливні вікна.

### Dashboard

Відкривається кліком по годиннику. Усередині — Wi-Fi, Bluetooth, мікрофон, DND, гучність, яскравість, сповіщення, календар і моніторинг системи.

### Control Center

Окреме вікно налаштувань із бічним меню. Розділ «Шпалери» поки залишається заглушкою «У розробці»: вкладка видима, але налаштування шпалер вимкнені. Вихідний код WallpaperPicker і WallpaperService збережено, його буде ввімкнено пізніше.

### Workspace Overview

Повноекранний огляд робочих столів Hyprland: прев'ю вікон, перемикання столів і перенесення вікон. Відкривається через IPC `workspaceoverview`.

### Сповіщення

Один NotificationServer на `org.freedesktop.Notifications`, історія, DND і спливні тости. Параметри позиції, розміру й тривалості змінюються в налаштуваннях. Інший notification daemon запускати одночасно не можна.

### Clipboard Manager

Показує історію `cliphist`, уміє шукати, фільтрувати, копіювати та видаляти записи, а також будувати прев'ю зображень. Потрібні `cliphist`, `wl-copy` і watcher-и `wl-paste`.

### QuickLauncher і Command Palette

QuickLauncher — віджет зі списком `.desktop`-застосунків і обраним. Command Palette шукає за застосунками, діями оболонки, налаштуваннями, вікнами й робочими столами; відкривається через IPC `palette`.

### Local AI

Бічна панель надсилає запити на OpenAI-сумісний endpoint. За замовчуванням це LM Studio на `127.0.0.1:1234`. Адреса, модель і таймаут задаються в `settings.json` у секції `LocalAI`.

### Теми

Зовнішній вигляд налаштовується без перезапуску: Colorif, градієнти, палітри, акценти, прозорість і ефекти.

### Керування моніторами

Можна переглядати виходи, режими, масштаб, поворот і позицію. Для класичного `hyprland.conf` використовується `hyprctl keyword monitor`, для Lua-конфігурації — `hyprctl eval`. Кнопка Identify не реалізована й прихована. Перед зміною налаштувань моніторів краще зберегти робочу конфігурацію.

## Вимоги та сумісність

Обов'язково потрібні Linux із Wayland, Hyprland (орієнтир — 0.57), Quickshell 0.3.2 і новіше, Qt 6.8+ (перевірялося на Qt 6.12), `hyprctl`, а також базові утиліти на кшталт bash, coreutils, grep і sed. Інсталятор перевіряє наявність `quickshell` і `hyprctl`; пакети сам не встановлює.

Для окремих функцій знадобляться:

- `nmcli` / NetworkManager — для Wi-Fi;
- BlueZ і `bluetoothctl` — для Bluetooth;
- PipeWire і WirePlumber — для звуку;
- `brightnessctl` — для зміни яскравості;
- `cliphist`, `wl-copy`, `wl-paste` — для Clipboard Manager;
- `cava` — для аудіовізуалізатора;
- `socat` — для live-оновлень віджета Overview;
- `qmake6` або `qtpaths6` — для визначення AVIF;
- `nvidia-smi` — для NVIDIA-телеметрії (викликається лише за наявності NVIDIA);
- Nerd Font — для іконок;
- LM Studio — для Local AI;
- інтернет — для погоди й онлайн-текстів пісень.

Без будь-якого з необов'язкових компонентів оболонка запускається, але відповідна функція буде недоступна або покаже помилку.

Сумісність:

- CachyOS і Arch Linux — інсталятор підтримує, перевірявся на CachyOS.
- NVIDIA, AMD та Intel GPU — код підтримує телеметрію, але перевірена лише початкова конфігурація.
- Один і кілька моніторів — логіка є, застосування налаштувань моніторів треба перевіряти на конкретному залізі.
- Масштабування 100–200% — повністю не перевірялося.
- Слабкий ПК — можливі високі витрати пам'яті під час старту й помітне фонове навантаження; профілювання не проводилося.

## Встановлення

```sh
git clone https://github.com/un11on/QuickShellUA.git
cd QuickShellUA
./install.sh
```

Скрипт встановлює файли в `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell` і не потребує root. Перед оновленням наявної інсталяції створюється копія в `${XDG_STATE_HOME:-$HOME/.local/state}/quickshellua/backups/install-*`.

```sh
./install.sh --dry-run       # подивитися план без змін
./install.sh --target DIR    # встановити в інший каталог
./install.sh --force         # замінити чужу конфігурацію, зберігши резервну копію
```

`settings.json`, `widgets.json`, `palette.json`, нотатки, задачі та інші користувацькі файли під час оновлення зберігаються.

### Запуск

```sh
quickshell -p ~/.config/quickshell/shell.qml
```

IPC-команди:

```sh
quickshell ipc call dashboard toggle
quickshell ipc call clipboard toggle
quickshell ipc call palette toggle
quickshell ipc call workspaceoverview toggle
quickshell ipc call wallpaper toggle
```

### Автозапуск у Hyprland

Для `hyprland.conf`:

```conf
exec-once = quickshell -p ~/.config/quickshell/shell.qml
```

Для Lua-конфігурації Hyprland додайте ту саму команду способом, який підтримує ваша версія.

Щоб працював Clipboard Manager, потрібні watcher-и:

```conf
exec-once = wl-paste --type text --watch cliphist store
exec-once = wl-paste --type image --watch cliphist store
```

## Оновлення

```sh
git pull
./install.sh
```

Інсталятор замінить файли оболонки, збереже користувацькі дані й створить резервну копію старої версії.

## Видалення та відновлення

```sh
./uninstall.sh                 # видалити файли QuickShellUA, налаштування залишити
./uninstall.sh --purge         # видалити також налаштування й дані (треба ввести PURGE)
./uninstall.sh --restore latest
```

Видаляються лише файли з `.quickshellua-manifest`; сам маніфест також видаляється. Перед видаленням створюється копія в `.../quickshellua/backups/uninstall-*`. Команда `--restore latest` повертає останню резервну копію `install-*`, а поточний каталог зберігає в `before-restore-*`.

## Відомі обмеження

- Лише Hyprland і Wayland.
- Вкладка «Шпалери» в Control Center показує «У розробці».
- NotificationServer може бути лише один: QuickShellUA займає `org.freedesktop.Notifications`.
- Кнопка Identify для моніторів прихована; застосування режимів і позицій треба перевіряти вручну.
- Метрики Intel, AMD і NVIDIA залежать від драйвера та доступних файлів sysfs.
- Інтерфейс переважно українською мовою.
- Погода запитується в Open-Meteo, тексти пісень — у LRCLIB і lyrics.ovh на запит, AI-запити йдуть на вказаний вами endpoint.

## Плани

- Доробити розділ «Шпалери» й перевірити його з `hyprpaper`.
- Перевірити керування моніторами на класичному `hyprland.conf` і на Lua-конфігурації.
- Зробити завантаження важких вікон лінивим і знизити стартові витрати пам'яті.
- Розширити матрицю тестів: GPU, масштабування, кілька моніторів.
- Додати скриншоти інших розділів і автоматичні перевірки QML.
- Визначитися з ліцензією.

## Ліцензія та автор

Автор проєкту — [un11on](https://github.com/un11on).

**Ліцензія поки не визначена.** Файлу `LICENSE` у репозиторії немає, тому називати проєкт повністю Open Source зарано: умови використання, зміни й поширення коду юридично не закріплені. Варіанти та розбір матеріалів лежать у [`docs/LICENSING.md`](docs/LICENSING.md).

Quickshell, Qt 6, Hyprland, PipeWire, `hyprpaper`, `cliphist`, ImageMagick, LM Studio та інші зовнішні інструменти до репозиторію не входять і поширюються за власними ліцензіями.
