//! Compact built-in Emoji + Nerd Fonts symbol table (EN + UK/RU tags, < 30 KB binary impact).

#[derive(Debug, Clone)]
pub struct SymbolMatch {
    pub glyph: &'static str,
    pub name: &'static str,
    pub tags: &'static str,
    #[cfg_attr(not(test), allow(dead_code))]
    pub is_nf: bool,
    pub score: f64,
}

struct Sym {
    glyph: &'static str,
    name: &'static str,
    tags: &'static str,
    is_nf: bool,
}

const SYMBOLS: &[Sym] = &[
    // --- Popular Emojis (EN + UK/RU) ---
    Sym { glyph: "🔥", name: "Fire", tags: "fire hot flame вогонь огонь полум'я пламя", is_nf: false },
    Sym { glyph: "🚀", name: "Rocket", tags: "rocket launch ship fast ракета запуск старт", is_nf: false },
    Sym { glyph: "⚡", name: "Lightning", tags: "zap bolt fast energy блискавка молния енергія", is_nf: false },
    Sym { glyph: "✨", name: "Sparkles", tags: "sparkles magic stars clean іскри зірки магія", is_nf: false },
    Sym { glyph: "❤️", name: "Red Heart", tags: "heart love like серце любов лайк", is_nf: false },
    Sym { glyph: "💙", name: "Blue Heart", tags: "heart blue ukraine синє серце україна", is_nf: false },
    Sym { glyph: "💛", name: "Yellow Heart", tags: "heart yellow ukraine жовте серце україна", is_nf: false },
    Sym { glyph: "🇺🇦", name: "Ukraine Flag", tags: "ua ukraine flag україна прапор", is_nf: false },
    Sym { glyph: "👍", name: "Thumbs Up", tags: "ok yes like good thumbsup палець клас добре", is_nf: false },
    Sym { glyph: "👎", name: "Thumbs Down", tags: "no bad dislike дизлайк погано", is_nf: false },
    Sym { glyph: "👏", name: "Clap", tags: "clap applause bravo оплески аплодисменты", is_nf: false },
    Sym { glyph: "🙌", name: "Raising Hands", tags: "hooray yay celebrate ура свято", is_nf: false },
    Sym { glyph: "🙏", name: "Folded Hands", tags: "please thanks pray дякую спасибо будь ласка", is_nf: false },
    Sym { glyph: "🤝", name: "Handshake", tags: "deal agree handshake рукостискання угода", is_nf: false },
    Sym { glyph: "💪", name: "Flexed Biceps", tags: "strong power muscle сила міць", is_nf: false },
    Sym { glyph: "👀", name: "Eyes", tags: "eyes look watch see очі глаза дивлюсь", is_nf: false },
    Sym { glyph: "🧠", name: "Brain", tags: "brain smart ai think мозок мозг розум", is_nf: false },
    Sym { glyph: "😀", name: "Grinning", tags: "smile happy grin посмішка улыбка радість", is_nf: false },
    Sym { glyph: "😂", name: "Joy", tags: "laugh lol haha сміх смех лол", is_nf: false },
    Sym { glyph: "🤣", name: "ROFL", tags: "rofl laugh lol ржач сміх", is_nf: false },
    Sym { glyph: "😊", name: "Blush", tags: "smile warm happy мило усмішка", is_nf: false },
    Sym { glyph: "😍", name: "Heart Eyes", tags: "love adore закоханий влюблен", is_nf: false },
    Sym { glyph: "😎", name: "Cool", tags: "cool sunglasses круто окуляри очки", is_nf: false },
    Sym { glyph: "🤔", name: "Thinking", tags: "think hmm wonder думаю думка", is_nf: false },
    Sym { glyph: "😮", name: "Surprised", tags: "wow omg surprise ого здивування", is_nf: false },
    Sym { glyph: "😢", name: "Cry", tags: "sad cry tear сум сльози грусть", is_nf: false },
    Sym { glyph: "😭", name: "Sob", tags: "cry sob sad плач ридаю", is_nf: false },
    Sym { glyph: "😡", name: "Angry", tags: "angry mad rage злий злость гнів", is_nf: false },
    Sym { glyph: "🤯", name: "Mind Blown", tags: "mindblown wow shock шок вибух", is_nf: false },
    Sym { glyph: "🥳", name: "Party", tags: "party birthday celebrate свято вечірка", is_nf: false },
    Sym { glyph: "😴", name: "Sleeping", tags: "sleep tired zzz сон спати", is_nf: false },
    Sym { glyph: "🤓", name: "Nerd", tags: "nerd geek glasses ботан гік", is_nf: false },
    Sym { glyph: "💀", name: "Skull", tags: "skull dead rip череп смерть", is_nf: false },
    Sym { glyph: "👻", name: "Ghost", tags: "ghost boo привид призрак", is_nf: false },
    Sym { glyph: "🤖", name: "Robot", tags: "robot bot ai робот бот", is_nf: false },
    Sym { glyph: "👽", name: "Alien", tags: "alien ufo прибулець нло", is_nf: false },
    Sym { glyph: "🎉", name: "Party Popper", tags: "tada party confetti congrats вітаю свято", is_nf: false },
    Sym { glyph: "🏆", name: "Trophy", tags: "trophy win award кубок перемога", is_nf: false },
    Sym { glyph: "🎯", name: "Target", tags: "target goal bullseye ціль мета", is_nf: false },
    Sym { glyph: "💡", name: "Light Bulb", tags: "idea tip bulb ідея лампочка", is_nf: false },
    Sym { glyph: "📌", name: "Pushpin", tags: "pin fix note шпилька закріпити", is_nf: false },
    Sym { glyph: "📎", name: "Paperclip", tags: "clip attach file скріпка файл", is_nf: false },
    Sym { glyph: "📝", name: "Memo", tags: "note write edit нотатка заметка текст", is_nf: false },
    Sym { glyph: "📚", name: "Books", tags: "books docs read study книги документація", is_nf: false },
    Sym { glyph: "🔍", name: "Magnifying Glass", tags: "search find zoom пошук поиск лупа", is_nf: false },
    Sym { glyph: "🔒", name: "Locked", tags: "lock secure private замок безпека", is_nf: false },
    Sym { glyph: "🔓", name: "Unlocked", tags: "unlock open відкрито", is_nf: false },
    Sym { glyph: "🔑", name: "Key", tags: "key auth secret password ключ пароль", is_nf: false },
    Sym { glyph: "🛡️", name: "Shield", tags: "shield security protect щит захист", is_nf: false },
    Sym { glyph: "⚙️", name: "Gear", tags: "settings config gear налаштування настройки", is_nf: false },
    Sym { glyph: "🔧", name: "Wrench", tags: "tool fix wrench інструмент фікс", is_nf: false },
    Sym { glyph: "🔨", name: "Hammer", tags: "build hammer молоток збірка", is_nf: false },
    Sym { glyph: "🧪", name: "Test Tube", tags: "test lab experiment тест пробірка", is_nf: false },
    Sym { glyph: "🐛", name: "Bug", tags: "bug issue debug баг жук помилка", is_nf: false },
    Sym { glyph: "🧹", name: "Broom", tags: "clean sweep refactor прибирання очистка", is_nf: false },
    Sym { glyph: "📦", name: "Package", tags: "package box build release пакет пакунок реліз", is_nf: false },
    Sym { glyph: "🚀", name: "Deploy", tags: "deploy ship release деплой реліз", is_nf: false },
    Sym { glyph: "💻", name: "Laptop", tags: "laptop code dev computer ноутбук комп'ютер", is_nf: false },
    Sym { glyph: "🖥️", name: "Desktop", tags: "desktop monitor screen монітор екран", is_nf: false },
    Sym { glyph: "⌨️", name: "Keyboard", tags: "keyboard type клавіатура", is_nf: false },
    Sym { glyph: "🖱️", name: "Mouse", tags: "mouse click миша", is_nf: false },
    Sym { glyph: "📱", name: "Phone", tags: "phone mobile телефон смартфон", is_nf: false },
    Sym { glyph: "🎧", name: "Headphones", tags: "audio music headphones навушники музика", is_nf: false },
    Sym { glyph: "🎵", name: "Music Note", tags: "music song audio музика пісня нота", is_nf: false },
    Sym { glyph: "🔊", name: "Speaker High", tags: "volume sound audio звук гучність", is_nf: false },
    Sym { glyph: "🔇", name: "Muted", tags: "mute silent тиша без звуку", is_nf: false },
    Sym { glyph: "📷", name: "Camera", tags: "camera photo screenshot фото скріншот", is_nf: false },
    Sym { glyph: "🎨", name: "Palette", tags: "art color theme palette палітра тема кольори", is_nf: false },
    Sym { glyph: "🖼️", name: "Framed Picture", tags: "wallpaper image picture шпалери картинка", is_nf: false },
    Sym { glyph: "🌐", name: "Globe", tags: "web internet network мережа інтернет", is_nf: false },
    Sym { glyph: "📡", name: "Satellite", tags: "signal wifi wireless сигнал вайфай", is_nf: false },
    Sym { glyph: "🔋", name: "Battery", tags: "battery power charge батарея заряд", is_nf: false },
    Sym { glyph: "🔌", name: "Plug", tags: "power plug cable живлення кабель", is_nf: false },
    Sym { glyph: "⏱️", name: "Stopwatch", tags: "timer time speed benchmark таймер секундомір", is_nf: false },
    Sym { glyph: "⏰", name: "Alarm Clock", tags: "alarm clock time будильник час", is_nf: false },
    Sym { glyph: "📅", name: "Calendar", tags: "calendar date schedule календар дата", is_nf: false },
    Sym { glyph: "📊", name: "Bar Chart", tags: "stats graph monitor графік статистика", is_nf: false },
    Sym { glyph: "📈", name: "Chart Up", tags: "growth perf trend ріст продуктивність", is_nf: false },
    Sym { glyph: "📉", name: "Chart Down", tags: "drop lower memory зниження", is_nf: false },
    Sym { glyph: "💰", name: "Money Bag", tags: "money cash currency price гроші валюта", is_nf: false },
    Sym { glyph: "💳", name: "Credit Card", tags: "card pay payment картка оплата", is_nf: false },
    Sym { glyph: "☀️", name: "Sun", tags: "sun sunny day light сонце день світло", is_nf: false },
    Sym { glyph: "🌙", name: "Crescent Moon", tags: "moon night dark місяць ніч темно", is_nf: false },
    Sym { glyph: "⭐", name: "Star", tags: "star favorite зірка обране", is_nf: false },
    Sym { glyph: "🌧️", name: "Rain", tags: "rain weather cloud дощ погода", is_nf: false },
    Sym { glyph: "❄️", name: "Snowflake", tags: "snow cold winter сніг зима холод", is_nf: false },
    Sym { glyph: "🌈", name: "Rainbow", tags: "rainbow colors веселка кольори", is_nf: false },
    Sym { glyph: "☕", name: "Coffee", tags: "coffee cafe break кава кофе", is_nf: false },
    Sym { glyph: "🍕", name: "Pizza", tags: "pizza food піца їжа", is_nf: false },
    Sym { glyph: "🍔", name: "Burger", tags: "burger food бургер їжа", is_nf: false },
    Sym { glyph: "🦀", name: "Crab (Rust)", tags: "crab rust ferris краб раст", is_nf: false },
    Sym { glyph: "🐧", name: "Penguin (Linux)", tags: "penguin linux tux пінгвін лінукс", is_nf: false },
    Sym { glyph: "🐱", name: "Cat", tags: "cat kitty кіт котик", is_nf: false },
    Sym { glyph: "🐶", name: "Dog", tags: "dog puppy собака пес", is_nf: false },
    Sym { glyph: "🦊", name: "Fox", tags: "fox firefox лисиця", is_nf: false },
    Sym { glyph: "🦉", name: "Owl", tags: "owl night сова", is_nf: false },
    Sym { glyph: "🐉", name: "Dragon", tags: "dragon дракон", is_nf: false },
    Sym { glyph: "✅", name: "Check Mark", tags: "done ok yes pass готово ок галочка", is_nf: false },
    Sym { glyph: "❌", name: "Cross Mark", tags: "no error fail wrong помилка ні хрестик", is_nf: false },
    Sym { glyph: "⚠️", name: "Warning", tags: "warn warning alert увага попередження", is_nf: false },
    Sym { glyph: "ℹ️", name: "Info", tags: "info help інфо довідка", is_nf: false },
    Sym { glyph: "❓", name: "Question", tags: "question ask питання вопрос", is_nf: false },
    Sym { glyph: "❗", name: "Exclamation", tags: "important bang важливо оклик", is_nf: false },
    Sym { glyph: "🔴", name: "Red Circle", tags: "red dot record червоний", is_nf: false },
    Sym { glyph: "🟢", name: "Green Circle", tags: "green dot online зелений", is_nf: false },
    Sym { glyph: "🟡", name: "Yellow Circle", tags: "yellow dot warn жовтий", is_nf: false },
    Sym { glyph: "🔵", name: "Blue Circle", tags: "blue dot синій", is_nf: false },
    Sym { glyph: "➡️", name: "Right Arrow", tags: "arrow right next стрілка вправо", is_nf: false },
    Sym { glyph: "⬅️", name: "Left Arrow", tags: "arrow left back стрілка вліво", is_nf: false },
    Sym { glyph: "⬆️", name: "Up Arrow", tags: "arrow up стрілка вгору", is_nf: false },
    Sym { glyph: "⬇️", name: "Down Arrow", tags: "arrow down стрілка вниз", is_nf: false },

    // --- Nerd Fonts Icons (Linux, Dev, System, UI) ---
    Sym { glyph: "", name: "Arch Linux", tags: "nf arch linux distro os арч лінукс", is_nf: true },
    Sym { glyph: "", name: "Linux Tux", tags: "nf linux kernel os пінгвін лінукс", is_nf: true },
    Sym { glyph: "", name: "NixOS", tags: "nf nix nixos linux distro", is_nf: true },
    Sym { glyph: "", name: "Fedora", tags: "nf fedora linux distro", is_nf: true },
    Sym { glyph: "", name: "Ubuntu", tags: "nf ubuntu linux distro", is_nf: true },
    Sym { glyph: "", name: "Debian", tags: "nf debian linux distro", is_nf: true },
    Sym { glyph: "", name: "Rust", tags: "nf rust cargo lang code раст", is_nf: true },
    Sym { glyph: "", name: "C++", tags: "nf cpp c++ lang code", is_nf: true },
    Sym { glyph: "", name: "C", tags: "nf c lang code", is_nf: true },
    Sym { glyph: "", name: "Python", tags: "nf python py lang code", is_nf: true },
    Sym { glyph: "", name: "TypeScript", tags: "nf typescript ts js web", is_nf: true },
    Sym { glyph: "", name: "JavaScript", tags: "nf javascript js web", is_nf: true },
    Sym { glyph: "", name: "Go", tags: "nf go golang lang", is_nf: true },
    Sym { glyph: "", name: "Lua", tags: "nf lua hyprland neovim", is_nf: true },
    Sym { glyph: "", name: "Neovim", tags: "nf neovim nvim vim editor редактор", is_nf: true },
    Sym { glyph: "", name: "Node.js", tags: "nf node nodejs js", is_nf: true },
    Sym { glyph: "", name: "Docker", tags: "nf docker container докер", is_nf: true },
    Sym { glyph: "", name: "Git", tags: "nf git vcs commit branch гіт", is_nf: true },
    Sym { glyph: "", name: "GitHub", tags: "nf github git repo гітхаб", is_nf: true },
    Sym { glyph: "", name: "Git Branch", tags: "nf git branch гілка", is_nf: true },
    Sym { glyph: "", name: "Terminal", tags: "nf terminal shell bash kitty console термінал консоль", is_nf: true },
    Sym { glyph: "", name: "Console", tags: "nf terminal shell prompt консоль", is_nf: true },
    Sym { glyph: "󰆍", name: "Code Shell", tags: "nf code command terminal команда", is_nf: true },
    Sym { glyph: "󰒓", name: "Settings Cog", tags: "nf settings gear config налаштування", is_nf: true },
    Sym { glyph: "󰍛", name: "CPU Chip", tags: "nf cpu processor chip процесор", is_nf: true },
    Sym { glyph: "󰘚", name: "RAM Memory", tags: "nf ram memory chip пам'ять", is_nf: true },
    Sym { glyph: "󰢮", name: "GPU Card", tags: "nf gpu graphics video відеокарта", is_nf: true },
    Sym { glyph: "󰋊", name: "Hard Drive", tags: "nf disk storage nvme ssd диск накопичувач", is_nf: true },
    Sym { glyph: "󰤨", name: "Wi-Fi", tags: "nf wifi wireless network вайфай мережа", is_nf: true },
    Sym { glyph: "󰈀", name: "Ethernet", tags: "nf ethernet lan network кабель мережа", is_nf: true },
    Sym { glyph: "󰂯", name: "Bluetooth", tags: "nf bluetooth bt блютуз", is_nf: true },
    Sym { glyph: "󰕾", name: "Volume High", tags: "nf audio volume sound звук гучність", is_nf: true },
    Sym { glyph: "󰝟", name: "Volume Mute", tags: "nf audio mute silent тиша", is_nf: true },
    Sym { glyph: "󰍬", name: "Microphone", tags: "nf mic microphone мікрофон", is_nf: true },
    Sym { glyph: "󰃠", name: "Brightness", tags: "nf brightness sun light яскравість", is_nf: true },
    Sym { glyph: "󰁹", name: "Battery Full", tags: "nf battery power charge батарея", is_nf: true },
    Sym { glyph: "󰂄", name: "Battery Charging", tags: "nf battery charging power зарядка", is_nf: true },
    Sym { glyph: "󰐥", name: "Power", tags: "nf power shutdown живлення вимкнути", is_nf: true },
    Sym { glyph: "󰌾", name: "Lock", tags: "nf lock screen security блокування замок", is_nf: true },
    Sym { glyph: "󰜉", name: "Reboot", tags: "nf reboot restart перезавантажити", is_nf: true },
    Sym { glyph: "󰤄", name: "Sleep / Suspend", tags: "nf sleep suspend moon сон", is_nf: true },
    Sym { glyph: "󰍃", name: "Logout", tags: "nf logout exit вихід", is_nf: true },
    Sym { glyph: "󰅌", name: "Clipboard", tags: "nf clipboard copy paste буфер копіювати", is_nf: true },
    Sym { glyph: "󰈙", name: "Document / Note", tags: "nf note file document markdown нотатка файл", is_nf: true },
    Sym { glyph: "󰉋", name: "Folder", tags: "nf folder dir directory папка тека", is_nf: true },
    Sym { glyph: "󰋩", name: "Image / Wallpaper", tags: "nf image picture wallpaper шпалери зображення", is_nf: true },
    Sym { glyph: "󰏘", name: "Theme Palette", tags: "nf palette color theme тема палітра", is_nf: true },
    Sym { glyph: "󰂚", name: "Notification Bell", tags: "nf notification bell alert сповіщення дзвінок", is_nf: true },
    Sym { glyph: "󰂛", name: "Do Not Disturb", tags: "nf dnd mute bell не турбувати", is_nf: true },
    Sym { glyph: "󰥔", name: "Clock / Timer", tags: "nf clock time timer годинник таймер", is_nf: true },
    Sym { glyph: "󰃭", name: "Calendar", tags: "nf calendar date календар", is_nf: true },
    Sym { glyph: "󰖐", name: "Weather Cloud", tags: "nf weather cloud погода хмара", is_nf: true },
    Sym { glyph: "󰔏", name: "Thermometer", tags: "nf temp temperature thermometer температура", is_nf: true },
    Sym { glyph: "󰌌", name: "Keyboard", tags: "nf keyboard layout keys клавіатура", is_nf: true },
    Sym { glyph: "󰍹", name: "Display Monitor", tags: "nf display monitor screen дисплей монітор", is_nf: true },
    Sym { glyph: "󰐃", name: "Pin", tags: "nf pin tack закріпити", is_nf: true },
    Sym { glyph: "󰩹", name: "Trash Delete", tags: "nf trash delete remove видалити кошик", is_nf: true },
    Sym { glyph: "󰍉", name: "Search", tags: "nf search find lookup пошук", is_nf: true },
    Sym { glyph: "󰀻", name: "Apps Grid", tags: "nf apps launcher grid програми", is_nf: true },
    Sym { glyph: "󰕮", name: "Widgets", tags: "nf widget dashboard віджет", is_nf: true },
    Sym { glyph: "󰝚", name: "Music / Media", tags: "nf music media player музика плеєр", is_nf: true },
    Sym { glyph: "󰐊", name: "Play", tags: "nf play start media грати", is_nf: true },
    Sym { glyph: "󰏤", name: "Pause", tags: "nf pause media пауза", is_nf: true },
    Sym { glyph: "󰗠", name: "Check Circle", tags: "nf check ok success done ок готово", is_nf: true },
    Sym { glyph: "󰅖", name: "Close X", tags: "nf close cancel x закрити", is_nf: true },
    Sym { glyph: "󰇀", name: "Calculator", tags: "nf calc calculator math калькулятор", is_nf: true },
    Sym { glyph: "󰑭", name: "Convert / Ruler", tags: "nf convert unit ruler конвертер", is_nf: true },
    Sym { glyph: "󰘧", name: "Hex / Binary", tags: "nf hex bin code base система числення", is_nf: true },
    Sym { glyph: "󰧑", name: "AI Spark / Brain", tags: "nf ai intelligence brain chat ші інтелект", is_nf: true },
    Sym { glyph: "", name: "Discord", tags: "nf discord chat діскорд", is_nf: true },
    Sym { glyph: "", name: "Telegram", tags: "nf telegram chat телеграм", is_nf: true },
    Sym { glyph: "", name: "Spotify", tags: "nf spotify music спотіфай", is_nf: true },
    Sym { glyph: "", name: "Steam", tags: "nf steam games стім ігри", is_nf: true },
    Sym { glyph: "", name: "Firefox", tags: "nf firefox browser браузер", is_nf: true },
    Sym { glyph: "", name: "Chrome", tags: "nf chrome chromium browser браузер", is_nf: true },
];

/// Search symbols when query starts with `:` (emoji + NF) or `nf` / `nf ` (Nerd Fonts only).
pub fn search_symbols(input: &str, limit: usize) -> Option<Vec<SymbolMatch>> {
    let trimmed = input.trim();
    let (nf_only, raw_q) = if let Some(rest) = trimmed.strip_prefix(':') {
        (false, rest.trim())
    } else if trimmed.eq_ignore_ascii_case("nf") {
        (true, "")
    } else {
        let rest = trimmed
            .strip_prefix("nf ")
            .or_else(|| trimmed.strip_prefix("NF "))
            .or_else(|| trimmed.strip_prefix("Nf "))?;
        (true, rest.trim())
    };

    let q_low = raw_q.to_lowercase();
    let tokens: Vec<&str> = q_low.split_whitespace().collect();
    let mut out = Vec::new();

    for s in SYMBOLS {
        if nf_only && !s.is_nf {
            continue;
        }
        let score = if q_low.is_empty() {
            100.0
        } else {
            let name_low = s.name.to_lowercase();
            let tags_low = s.tags.to_lowercase();
            let mut sc = 0.0;
            if name_low == q_low {
                sc += 500.0;
            } else if name_low.starts_with(&q_low) {
                sc += 350.0;
            } else if name_low.contains(&q_low) {
                sc += 240.0;
            }
            if tags_low.split_whitespace().any(|t| t == q_low) {
                sc += 320.0;
            } else if tags_low.contains(&q_low) {
                sc += 180.0;
            }
            if sc == 0.0 && tokens.len() > 1
                && tokens.iter().all(|t| name_low.contains(t) || tags_low.contains(t))
            {
                sc = 120.0;
            }
            sc
        };
        if score > 0.0 {
            out.push(SymbolMatch {
                glyph: s.glyph,
                name: s.name,
                tags: s.tags,
                is_nf: s.is_nf,
                score,
            });
        }
    }

    out.sort_by(|a, b| {
        b.score
            .partial_cmp(&a.score)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| a.name.cmp(b.name))
    });
    if limit > 0 && out.len() > limit {
        out.truncate(limit);
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_emojis_and_nerd_fonts_en_and_uk() {
        let fire = search_symbols(":fire", 5).unwrap();
        assert!(!fire.is_empty());
        assert_eq!(fire[0].glyph, "🔥");

        let fire_uk = search_symbols(":вогонь", 5).unwrap();
        assert_eq!(fire_uk[0].glyph, "🔥");

        let arch = search_symbols(":arch", 5).unwrap();
        assert_eq!(arch[0].glyph, "");

        let nf_term = search_symbols("nf terminal", 5).unwrap();
        assert!(!nf_term.is_empty());
        assert!(nf_term.iter().all(|m| m.is_nf));
        assert_eq!(nf_term[0].glyph, "");

        let nf_rust = search_symbols("nf rust", 5).unwrap();
        assert_eq!(nf_rust[0].glyph, "");

        assert!(search_symbols("normal text", 5).is_none());
    }
}
