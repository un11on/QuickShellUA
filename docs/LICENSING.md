# Ліцензування та походження матеріалів

`LICENSE` додано: проєкт QuickShellUA поширюється на умовах **GNU General Public License v3.0 only** (`GPL-3.0-only`). Повний текст ліцензії міститься у файлі [`LICENSE`](../LICENSE).

## 1. Категорії матеріалів у release

### Власні вихідники QuickShellUA

- Власні QML/JavaScript-компоненти в `shell.qml` та `components/`, Rust-бекенд у `native/` (крейт `qsua` і робочі крейти), попередньо скомпільовані GLSL-шейдери в `shaders/`.
- Скрипти встановлення, видалення й пакування: `install.sh`, `uninstall.sh`, `install/get.sh`, `scripts/lib/`, `packaging/aur/`, а також тести установщика `install/tests/`.
- Валідатор перекладів `scripts/check_i18n.py`, документація `README.md`, `CHANGELOG.md`, `docs/LICENSING.md`.

Ці матеріали є авторською реалізацією проєкту й поширюються під `GPL-3.0-only` відповідно до `LICENSE`.

### Кольорові значення та HEX-палітри

Файли `components/settings/ThemePresets.js`, `components/Theme.qml` і пресети в `components/settings/AppearancePage.qml` містять набори кольорів і назви палітр (Catppuccin Mocha, Dracula, Nord, Gruvbox, Tokyo Night, Rosewood тощо).

- Прості числові значення кольорів (HEX) і кольорові схеми самі по собі зазвичай не є об'єктами авторського права.
- Назви палітр можуть бути торговельними марками або проєктами з власними умовами; під час копіювання готових файлів палітр (а не лише HEX-значень) потрібно враховувати їхні ліцензії (наприклад, MIT для Catppuccin).
- У release немає імпортованих файлів сторонніх тем або шрифтів. Рекомендується додати в README/`NOTICE` подяку авторам палітр і не використовувати їхні логотипи.

### Сторонні вихідники та бібліотеки

- **Quickshell** і **Qt 6** не входять до release; це зовнішні runtime/бібліотеки, які встановлюються системою.
- Сторонній JavaScript/QML-код у release не виявлено: `MonitorParsers.js`, `NotificationAppearance.js`, `ClipboardFormat.js`, `ThemeEffectsData.js` та обробники парсингу є частиною проєкту.
- Зовнішні утиліти (`hyprctl`, `hyprpaper`, `nmcli`, `bluetoothctl`, `wpctl`, `pactl`, `brightnessctl`, `cliphist`, `wl-copy`/`wl-paste`, `socat`, `magick`, `cava`, `ffprobe`, `python3`, `smartctl`, `sensors`, `nvidia-smi`, `intel_gpu_top`, `pkexec`/`sudo`, `paru`/`yay`, `flatpak`, `checkupdates`, `qmake6`/`qtpaths6`, LM Studio тощо) не розповсюджуються разом із проєктом і мають власні ліцензії.

### Іконки, шрифти, зображення й відео

- Іконки в інтерфейсі — Unicode-символи Nerd Font; файли шрифту не постачаються.
- У `assets/screenshots/` включено сім JPEG-скриншотів інтерфейсу проєкту: `control-center-home.jpg`, `control-center-monitoring.jpg`, `settings-appearance.jpg`, `system-monitor-disks.jpg`, `system-monitor-graphics.jpg`, `widgets-catalog.jpg`, `interface-language.jpg`. Це матеріали проєкту; перед публікацією власник має підтвердити, що на них немає сторонніх зображень із несумісними ліцензіями (наприклад, обкладинок музики чи чужих шпалер).
- Демонстраційне відео `assets/demo/quickshellua-demo.mp4` (~102 МБ) є матеріалом проєкту, ігнорується Git (`assets/demo/*.mp4`) і публікується як GitHub Release asset `demo-2026-12-18`; до складу Git-репозиторію та встановлення воно не входить.
- Користувацькі шпалери завантажуються з папки користувача, а не з репозиторію.

### Мережеві сервіси та локальний AI

- Назви сервісів **Open-Meteo** (погода й геокодування), **LRCLIB**, **Megalobiz**, **lyrics.ovh** (тексти пісень) і **LM Studio** використовуються лише як посилання на зовнішні API/сервіси; їхній код і дані не включено.
- Локальний AI надсилає запити на налаштовуваний OpenAI-сумісний endpoint (типово `http://127.0.0.1:1234/v1/chat/completions`); жодна модель і сервер не постачаються.
- Відповідальність за дотримання умов використання цих сервісів і завантажених моделей лежить на користувачі.

### Інші матеріали

- Внутрішні звіти, сесії, резервні копії, тести, прототипи й користувацькі дані до release не входять.

## 2. Ліцензія проєкту

QuickShellUA випускається під **GPL-3.0-only** (GNU General Public License, версія 3, лише ця версія). Повний текст: [`LICENSE`](../LICENSE). SPDX-ідентифікатор `GPL-3.0-only` також зазначено в `README.md`, `native/Cargo.toml` (workspace) та `packaging/aur/*/PKGBUILD`.

Перед публікацією нових матеріалів власнику варто:

1. Підтвердити авторство всіх нових файлів у release.
2. Перевірити, чи не копіювалися цілком сторонні теми/палітри/іконки, а також чи немає на скриншотах і відео сторонніх матеріалів із несумісними ліцензіями.
3. За потреби додати `NOTICE` або `THIRD_PARTY.md` для сторонніх матеріалів.

## 3. Що не включено до release

- `settings.json`, `widgets.json`, `palette.json`;
- історія Clipboard Manager (зберігається поза проєктом, у `cliphist`);
- історія Command Palette;
- резервні копії, тестові файли, прототипи, внутрішні звіти й baseline-каталоги.
