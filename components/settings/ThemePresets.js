.pragma library

// Curated additions for the Appearance gallery. Keeping preset data outside
// AppearancePage avoids turning the UI component into a 250-entry data file.

var _semantic = {
    "Літо": ["#35966e", "#cd8a23", "#d1525d"],
    "Осінь": ["#79955a", "#c88a37", "#c35b51"],
    "Весна": ["#469578", "#bc9038", "#c85d7a"],
    "Зима": ["#428f85", "#c08f48", "#c86175"],
    "Космос": ["#57b69e", "#ddaa68", "#d56b90"],
    "Cyber / Neon":       ["#42f5a7", "#ffe66d", "#ff5c8a"],
    "Ice / Arctic":       ["#66e3c4", "#ffd166", "#ff7b8b"],
    "Ocean / Abyss":      ["#3dd6b0", "#f5c76a", "#ff7085"],
    "Midnight / Space":   ["#55d6be", "#e8c56a", "#ff6f91"],
    "Violet / Amethyst":  ["#62d6a8", "#f4ca64", "#ff7894"],
    "Crimson / Ruby":     ["#64d68b", "#f5bf58", "#ff5d6c"],
    "Emerald / Forest":   ["#48d597", "#e8c45b", "#f16d7a"],
    "Amber / Gold":       ["#73cf8d", "#ffc857", "#f3808e"],
    "Graphite / Industrial": ["#55d6b3", "#e6bf67", "#f06f7d"],
    "Synthwave / Future": ["#4fe0b6", "#ffd166", "#ff668c"]
}

function _normal(name, category, bg, surf, acc, acc2, text, textSub, border, opacity) {
    var sem = _semantic[category]
    return {
        name: name, category: category, presetType: "normal",
        bg: bg, surf: surf, acc: acc, acc2: acc2,
        text: text, textSub: textSub, border: border,
        success: sem[0], warning: sem[1], error: sem[2],
        op: opacity || 0.88, gradEnabled: false
    }
}

function _hexIsLight(hex) {
    var s = String(hex || "")
    if (!/^#[0-9A-Fa-f]{6}$/.test(s)) return false
    var r = parseInt(s.substr(1, 2), 16) / 255
    var g = parseInt(s.substr(3, 2), 16) / 255
    var b = parseInt(s.substr(5, 2), 16) / 255
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.5
}

function _mixHex(hexA, hexB, t) {
    var a = String(hexA || ""), b = String(hexB || "")
    if (!/^#[0-9A-Fa-f]{6}$/.test(a) || !/^#[0-9A-Fa-f]{6}$/.test(b)) return a || "#45475a"
    var ar = parseInt(a.substr(1, 2), 16), ag = parseInt(a.substr(3, 2), 16), ab = parseInt(a.substr(5, 2), 16)
    var br = parseInt(b.substr(1, 2), 16), bg = parseInt(b.substr(3, 2), 16), bb = parseInt(b.substr(5, 2), 16)
    function h(n) { var s = Math.round(Math.max(0, Math.min(255, n))).toString(16); return s.length < 2 ? "0" + s : s }
    return "#" + h(ar + (br - ar) * t) + h(ag + (bg - ag) * t) + h(ab + (bb - ab) * t)
}

function _gradient(name, category, bg, surf, acc, acc2, a7, a8, a9, a10, a11, a12, a13, a14) {
    var light = _hexIsLight(bg)
    var sem = light ? ["#277c57", "#956018", "#ad283e"] : (_semantic[category] || ["#7ed8ae", "#edc678", "#eb7a88"])
    var text, textSub, border, c1, c2, c3, intensity, applySurface
    // Підтримка 11-аргументного формату (name..acc2, c1, c2, c3, intensity, applySurface)
    // та повного 14-аргументного формату з явними text/textSub/border.
    if (typeof a10 === "number" || a12 === undefined) {
        c1 = a7; c2 = a8; c3 = a9 || ""
        intensity = typeof a10 === "number" ? a10 : 1.0
        applySurface = a11 === true
        text = light ? "#18202c" : "#eaf2fb"
        textSub = light ? "#526075" : "#9db1c7"
        border = light ? _mixHex(surf, "#000000", 0.14) : _mixHex(surf, "#ffffff", 0.16)
    } else {
        text = a7; textSub = a8; border = a9
        c1 = a10; c2 = a11; c3 = a12 || ""
        intensity = typeof a13 === "number" ? a13 : 1.0
        applySurface = a14 === true
    }
    return {
        name: name, category: category, presetType: "gradient",
        bg: bg, surf: surf, acc: acc, acc2: acc2,
        text: text, textSub: textSub, border: border,
        success: sem[0], warning: sem[1], error: sem[2], op: 1.0,
        gradEnabled: true, gradC1: c1, gradC2: c2, gradC3: c3,
        gradInt: intensity, gradDir: "horizontal",
        gradApplyBg: true, gradApplySurf: applySurface
    }
}

var normalPresets = [
    // Cyber / Neon
    _normal("Neon Ronin", "Cyber / Neon", "#080b12", "#121c2a", "#00e5ff", "#ff3cac", "#e8fbff", "#8bb8c7", "#234055", 0.90),
    _normal("Circuit Bloom", "Cyber / Neon", "#0b0710", "#211126", "#ff4fd8", "#39ffb6", "#ffeafa", "#c69abd", "#4d2850", 0.89),
    _normal("Quantum Lime", "Cyber / Neon", "#071008", "#132616", "#b6ff35", "#00d9a6", "#efffdc", "#a7c98a", "#315137", 0.90),
    _normal("Laser District", "Cyber / Neon", "#10070c", "#28101d", "#ff315f", "#31c8ff", "#ffe7ed", "#c59aa7", "#54243b", 0.89),
    _normal("Chrome Pulse", "Cyber / Neon", "#080d11", "#18242d", "#d9f3ff", "#00b8ff", "#eef8fc", "#93aab6", "#344852", 0.91),
    _normal("Digital Orchid", "Cyber / Neon", "#0e0815", "#241333", "#d45cff", "#48d7ff", "#f7eaff", "#b99ac9", "#4b2b61", 0.88),
    _normal("Plasma Grid", "Cyber / Neon", "#070a16", "#111d36", "#537bff", "#ff4db8", "#e8edff", "#929fc6", "#293b69", 0.90),
    _normal("Voltage Noir", "Cyber / Neon", "#090909", "#1d1a12", "#ffe44d", "#ff7a1a", "#fff8d9", "#c9ba83", "#4a4121", 0.92),
    _normal("Pixel Reactor", "Cyber / Neon", "#06110f", "#102924", "#00ffc6", "#8e6bff", "#ddfff7", "#84bfb1", "#20554b", 0.90),
    _normal("Ultraviolet Wire", "Cyber / Neon", "#0b0614", "#1d1030", "#9f55ff", "#ff5fd1", "#f2e8ff", "#b59bc8", "#42275f", 0.89),

    // Ice / Arctic
    _normal("Polar Glass", "Ice / Arctic", "#07131b", "#102733", "#a8edff", "#55bde8", "#effcff", "#a6c8d4", "#294c5c", 0.86),
    _normal("Arctic Signal", "Ice / Arctic", "#07101e", "#10203b", "#65c7ff", "#c4f4ff", "#eaf7ff", "#9ebbd0", "#284567", 0.88),
    _normal("Frostbyte", "Ice / Arctic", "#09121a", "#172633", "#74f0e2", "#7aa8ff", "#ecfffd", "#9fc8c5", "#31505b", 0.88),
    _normal("Cryo Chamber", "Ice / Arctic", "#050d14", "#0d1c29", "#43d9ff", "#6f8fff", "#e2f8ff", "#87aabd", "#203b50", 0.91),
    _normal("Winter Circuit", "Ice / Arctic", "#0c1118", "#1b2732", "#b8dcff", "#69a8e8", "#f2f7fc", "#aab8c7", "#384b5d", 0.87),
    _normal("Icebound Steel", "Ice / Arctic", "#0b1015", "#1e282f", "#9fd7e8", "#8099b2", "#edf5f7", "#a4b3ba", "#3b4a52", 0.90),
    _normal("Boreal Night", "Ice / Arctic", "#051516", "#0c2b2b", "#55e6c1", "#66bfff", "#e6fff9", "#8cc8bd", "#21524f", 0.88),
    _normal("Frozen Quartz", "Ice / Arctic", "#100f1b", "#242239", "#c2b8ff", "#8ddcff", "#f5f2ff", "#b2aacb", "#484365", 0.87),
    _normal("Snowblind Core", "Ice / Arctic", "#0d151b", "#202f39", "#e3f7ff", "#89c7dc", "#f7fcff", "#b5c7cf", "#415762", 0.86),
    _normal("Permafrost Blue", "Ice / Arctic", "#07101a", "#10223a", "#4f9cff", "#7ee8ff", "#e8f2ff", "#91abc7", "#29466d", 0.90),

    // Ocean / Abyss
    _normal("Abyssal Lantern", "Ocean / Abyss", "#020c12", "#071d29", "#18c7d9", "#71f5d4", "#dcfbff", "#7fb1bd", "#164050", 0.91),
    _normal("Mariana Code", "Ocean / Abyss", "#020810", "#061726", "#1677ff", "#00c9c8", "#e0efff", "#7795b3", "#163454", 0.92),
    _normal("Trench Sapphire", "Ocean / Abyss", "#03091a", "#0a1734", "#3d73ff", "#56d8ff", "#e4eaff", "#8495be", "#20366b", 0.90),
    _normal("Biolume Depths", "Ocean / Abyss", "#03110f", "#082824", "#36f2b3", "#16a8c7", "#ddfff5", "#83bcae", "#195047", 0.89),
    _normal("Pelagic Night", "Ocean / Abyss", "#061117", "#102630", "#49b8d1", "#8de3ed", "#e2f7fb", "#8baab2", "#28505b", 0.89),
    _normal("Nautilus Core", "Ocean / Abyss", "#091013", "#1d2929", "#e0b66a", "#4bbcae", "#f4eee2", "#aaa28f", "#454b40", 0.88),
    _normal("Deep Current", "Ocean / Abyss", "#031018", "#09283a", "#00a6e8", "#00dfc4", "#ddf7ff", "#79aabd", "#16506b", 0.91),
    _normal("Atlantic Void", "Ocean / Abyss", "#02070d", "#0a151f", "#468faf", "#82c6d9", "#e5f0f5", "#7f98a3", "#233a47", 0.93),
    _normal("Coral Shadow", "Ocean / Abyss", "#100b12", "#281a26", "#ff758f", "#4dd7c8", "#ffecef", "#c19da5", "#543441", 0.88),
    _normal("Tidal Monolith", "Ocean / Abyss", "#071013", "#172326", "#70b7be", "#9ee4d8", "#e8f3f2", "#96aaa8", "#35494a", 0.90),

    // Midnight / Space
    _normal("Event Horizon", "Midnight / Space", "#020207", "#0c0b17", "#6c63ff", "#f064c8", "#eeeeff", "#8f8daa", "#282545", 0.94),
    _normal("Void Observatory", "Midnight / Space", "#03050a", "#0c1420", "#67a5ff", "#b28cff", "#e8f0ff", "#8798b2", "#23334d", 0.92),
    _normal("Comet Wake", "Midnight / Space", "#070812", "#15172b", "#7fe7ff", "#ffb15c", "#eefcff", "#9eafc1", "#30375a", 0.89),
    _normal("Dark Matter", "Midnight / Space", "#030303", "#111116", "#8e7dff", "#6ad7c5", "#ededf4", "#8c8c9d", "#292935", 0.95),
    _normal("Eclipse Station", "Midnight / Space", "#09070c", "#1d1724", "#d88cff", "#ff765e", "#f6eefa", "#aa9aad", "#423348", 0.90),
    _normal("Cosmic Dust", "Midnight / Space", "#0d0b12", "#211c2a", "#c29bd8", "#78a5c8", "#f0ebf4", "#a69dac", "#463b50", 0.88),
    _normal("Pulsar Night", "Midnight / Space", "#040718", "#0c1535", "#3878ff", "#e552ff", "#e8edff", "#8795c1", "#20366d", 0.92),
    _normal("Orion Terminal", "Midnight / Space", "#040b09", "#0b1d17", "#5be3ad", "#7ea6ff", "#e3fff5", "#83aa9d", "#1f453a", 0.91),
    _normal("Moonless Orbit", "Midnight / Space", "#020407", "#091018", "#9ab6cc", "#627d98", "#ebf1f5", "#8495a1", "#20313e", 0.94),
    _normal("Astral Vault", "Midnight / Space", "#080714", "#18152b", "#ad84ff", "#55cbe8", "#f0eaff", "#a094bd", "#39315c", 0.90),

    // Violet / Amethyst
    _normal("Royal Amethyst", "Violet / Amethyst", "#11091a", "#27143a", "#b56cff", "#e3a0ff", "#f5eaff", "#b69bc9", "#4c2a67", 0.88),
    _normal("Violet Cathedral", "Violet / Amethyst", "#0e0a18", "#231831", "#8867d9", "#d6b4ff", "#f0eafa", "#a99bb9", "#463657", 0.89),
    _normal("Purple Singularity", "Violet / Amethyst", "#08040f", "#190a29", "#a100ff", "#ff4fd8", "#f5e4ff", "#b88bc7", "#42205e", 0.91),
    _normal("Mystic Aubergine", "Violet / Amethyst", "#150b15", "#2d192d", "#d07ac5", "#8cc8b5", "#f5e7f2", "#b29aaa", "#53354f", 0.87),
    _normal("Lavender Void", "Violet / Amethyst", "#0d0b16", "#211d31", "#b6a0ff", "#78c9e8", "#f2efff", "#aaa3c4", "#423d59", 0.88),
    _normal("Wisteria Night", "Violet / Amethyst", "#110d18", "#282034", "#a77bc8", "#e0a6bd", "#f2eaf6", "#ad9db6", "#4b3d56", 0.87),
    _normal("Arcane Plum", "Violet / Amethyst", "#160915", "#31142d", "#e04fae", "#9b7bff", "#fae8f5", "#bd97ad", "#5b2b50", 0.89),
    _normal("Imperial Iris", "Violet / Amethyst", "#0c0b1d", "#1d1b3d", "#6667d9", "#bd73e8", "#ececff", "#9a9bc4", "#373873", 0.90),
    _normal("Mauve Reactor", "Violet / Amethyst", "#130b12", "#2d1b2a", "#d48bb8", "#76d4c5", "#f5eaf1", "#b29ca9", "#543649", 0.87),
    _normal("Grape Nebula", "Violet / Amethyst", "#10071c", "#26103f", "#9345d6", "#f06ab3", "#f3e6ff", "#b092c6", "#4a2670", 0.89),

    // Crimson / Ruby
    _normal("Ruby Reactor", "Crimson / Ruby", "#150608", "#310d14", "#f23d5e", "#ff9472", "#ffe8ec", "#c89ba4", "#5d2230", 0.90),
    _normal("Scarlet Protocol", "Crimson / Ruby", "#110709", "#281116", "#d92d48", "#ff7188", "#fce7ea", "#bc969d", "#50232d", 0.90),
    _normal("Bloodstone Dark", "Crimson / Ruby", "#0e0707", "#231313", "#ad343e", "#d98a63", "#f3e6e4", "#a9908d", "#442828", 0.91),
    _normal("Garnet Forge", "Crimson / Ruby", "#14090a", "#2d1918", "#c84b50", "#e2a35f", "#f7e9e6", "#b89b96", "#55312f", 0.88),
    _normal("Crimson Circuit", "Crimson / Ruby", "#130508", "#300b13", "#ff234f", "#5ac8fa", "#ffe5eb", "#c9919e", "#5e1d2c", 0.91),
    _normal("Red Eclipse", "Crimson / Ruby", "#0a0608", "#1e1117", "#ea4c6a", "#885cff", "#fae9ed", "#ad939b", "#432832", 0.91),
    _normal("Cherry Armor", "Crimson / Ruby", "#17090f", "#321725", "#e75d86", "#d4a15f", "#fbe9ef", "#be9aa7", "#593044", 0.88),
    _normal("Carmine Night", "Crimson / Ruby", "#100609", "#260f17", "#c72c58", "#f27c97", "#f8e4ea", "#b58e9b", "#4d2133", 0.90),
    _normal("Rosefire Core", "Crimson / Ruby", "#16080b", "#34131a", "#ff5b6e", "#ffb15c", "#ffe9eb", "#c89c9f", "#622733", 0.89),
    _normal("Inferno Ruby", "Crimson / Ruby", "#180705", "#35100c", "#ff3d2e", "#ff9d3d", "#ffebe5", "#cb9d93", "#65271d", 0.90),

    // Emerald / Forest
    _normal("Emerald Canopy", "Emerald / Forest", "#06110c", "#10271b", "#35d98b", "#a3d95b", "#e2fbed", "#8eb5a0", "#24513a", 0.89),
    _normal("Moss Circuit", "Emerald / Forest", "#0a1008", "#1a2614", "#8fc45b", "#45c7a1", "#edf5e6", "#a0b092", "#394c30", 0.88),
    _normal("Jade Sentinel", "Emerald / Forest", "#06120f", "#0f2923", "#2ec4a0", "#7de08c", "#e0faf3", "#8db6aa", "#225348", 0.90),
    _normal("Pine Matrix", "Emerald / Forest", "#07100b", "#14241a", "#4fb477", "#84c95d", "#e6f3e9", "#91aa98", "#304a38", 0.89),
    _normal("Viridian Night", "Emerald / Forest", "#04110e", "#0b2923", "#00b894", "#4de3b0", "#dcfff5", "#7fb6a6", "#185044", 0.91),
    _normal("Fern Terminal", "Emerald / Forest", "#070d07", "#111d12", "#71d37b", "#b0cf63", "#e9f8e9", "#95ae96", "#2d4130", 0.91),
    _normal("Malachite Core", "Emerald / Forest", "#06120d", "#102b1e", "#20c76f", "#5ee0b2", "#e0fbee", "#82b398", "#20543a", 0.90),
    _normal("Rainforest Code", "Emerald / Forest", "#07120b", "#122b17", "#48d65f", "#29b8a2", "#e1f9e5", "#89b391", "#245332", 0.89),
    _normal("Basilisk Green", "Emerald / Forest", "#091005", "#1b260c", "#a2db3f", "#38c88d", "#effbdc", "#a4b989", "#3b4f20", 0.90),
    _normal("Woodland Signal", "Emerald / Forest", "#0b100a", "#1c261a", "#7fb06d", "#d0b866", "#edf2e9", "#a5afa0", "#3c4938", 0.88),

    // Amber / Gold
    _normal("Amber Forge", "Amber / Gold", "#151005", "#2d200a", "#ffbd38", "#e87431", "#fff4d8", "#c7ae7d", "#5a4318", 0.90),
    _normal("Golden Circuit", "Amber / Gold", "#120e05", "#28200c", "#e8c35a", "#51c8b0", "#faf3df", "#bbaa82", "#504521", 0.89),
    _normal("Brass Night", "Amber / Gold", "#100f0a", "#27241a", "#c7a85b", "#829d8b", "#f1eee4", "#aaa494", "#4c4636", 0.90),
    _normal("Saffron Terminal", "Amber / Gold", "#140f04", "#2e2108", "#f4b41f", "#80b951", "#fff2cf", "#c7a96e", "#5d4515", 0.91),
    _normal("Honeycomb Dark", "Amber / Gold", "#161105", "#30230b", "#f2c14e", "#d98d2b", "#fff5d9", "#c9b27f", "#60491b", 0.88),
    _normal("Bronze Reactor", "Amber / Gold", "#140b06", "#2b170d", "#c87941", "#e3b45b", "#f6e9df", "#b69a87", "#553020", 0.90),
    _normal("Solar Ochre", "Amber / Gold", "#171005", "#33230b", "#db9f2b", "#f2d16b", "#fcf1d8", "#c0aa78", "#624918", 0.89),
    _normal("Candlelight Code", "Amber / Gold", "#120d08", "#281d14", "#f0a85c", "#d7cf88", "#f9eee3", "#b8a28e", "#51402f", 0.87),
    _normal("Topaz Vault", "Amber / Gold", "#130d04", "#2c1d09", "#f5a524", "#69c7b0", "#fff1d6", "#c3a877", "#594015", 0.90),
    _normal("Desert Gold", "Amber / Gold", "#171108", "#302414", "#d6aa5c", "#9fbd73", "#f5eedf", "#b7aa91", "#5b4b31", 0.88),

    // Graphite / Industrial
    _normal("Titanium Shadow", "Graphite / Industrial", "#0c0f12", "#1c2329", "#aebcca", "#5ca7c8", "#eef2f5", "#969fa8", "#39444d", 0.91),
    _normal("Carbon Fiber", "Graphite / Industrial", "#090a0b", "#191b1d", "#d0d4d7", "#6d747a", "#eeeeef", "#95989b", "#34383b", 0.93),
    _normal("Graphene Core", "Graphite / Industrial", "#080b0d", "#151d21", "#72d1d8", "#9ca8b2", "#e6f1f2", "#899b9e", "#304248", 0.92),
    _normal("Gunmetal UI", "Graphite / Industrial", "#0c1115", "#1d2930", "#7f9daf", "#cf9e63", "#e8eef1", "#929fa6", "#3a4c56", 0.90),
    _normal("Steel Monolith", "Graphite / Industrial", "#101214", "#23282c", "#c2ccd2", "#758794", "#f0f2f3", "#9ca3a8", "#424a50", 0.90),
    _normal("Slate Machine", "Graphite / Industrial", "#0d1117", "#202936", "#82aaff", "#93a4b8", "#e8eef8", "#939eae", "#3d4a5e", 0.90),
    _normal("Tungsten Night", "Graphite / Industrial", "#0b0c0e", "#1d1f23", "#b2a58f", "#7c8997", "#ece9e4", "#9b9891", "#3d3d3e", 0.92),
    _normal("Chromium Dark", "Graphite / Industrial", "#090d10", "#172229", "#d3efff", "#55b8d6", "#eefaff", "#91aab5", "#304852", 0.91),
    _normal("Ash Terminal", "Graphite / Industrial", "#0e0e0d", "#20201d", "#b8c28a", "#7e9b88", "#eeeeea", "#9e9f94", "#3f4038", 0.91),
    _normal("Iron Protocol", "Graphite / Industrial", "#100d0d", "#251e1e", "#ba7373", "#9da8b3", "#f0e9e9", "#a59797", "#493939", 0.90),

    // Synthwave / Future
    _normal("Retro Laser", "Synthwave / Future", "#10091b", "#2a1740", "#ff4fb8", "#36d9ff", "#f8eaff", "#b69bc7", "#53306f", 0.89),
    _normal("VHS Horizon", "Synthwave / Future", "#120b18", "#2d1a35", "#f36fae", "#f6a84a", "#f8eaf3", "#b79aaa", "#57354f", 0.88),
    _normal("Arcade Midnight", "Synthwave / Future", "#070918", "#111d3b", "#3f7cff", "#ff4fd1", "#e8edff", "#8f9fc3", "#293e73", 0.91),
    _normal("Synth City", "Synthwave / Future", "#0d0718", "#221037", "#c94fff", "#00d6d6", "#f5e8ff", "#ad91c2", "#462668", 0.89),
    _normal("Cassette Neon", "Synthwave / Future", "#130b0f", "#2c1a24", "#ff6e8a", "#7bdff2", "#faecef", "#b99ca3", "#573443", 0.88),
    _normal("Future Console", "Synthwave / Future", "#050d0f", "#0e2427", "#00e6b8", "#5b9dff", "#e0fff9", "#82afa7", "#1d4a4e", 0.91),
    _normal("Vector Sunset", "Synthwave / Future", "#170b12", "#35172b", "#ff706d", "#b45cff", "#ffecee", "#c29ca6", "#653147", 0.88),
    _normal("Vapor Grid", "Synthwave / Future", "#0a0816", "#1c1730", "#73e9ff", "#d06cff", "#eefbff", "#a49bc0", "#39325a", 0.89),
    _normal("Analog Dream", "Synthwave / Future", "#141014", "#2a222a", "#d58fa5", "#81c7bd", "#f3ecef", "#aca1a6", "#4d424b", 0.87),
    _normal("Hyperdrive UI", "Synthwave / Future", "#05091a", "#0e1940", "#3178ff", "#7df9ff", "#e4edff", "#8599c4", "#203d7a", 0.92)
]

var thematicPresets = [
    // Осінь — 1-й ряд: 4 світлі, 2-й ряд: 4 темні (янтар, терракота, охра, мідь, кориця)
    _normal("Golden Park", "Осінь", "#faf1db", "#eee0bc", "#b46414", "#7a6b24", "#2e2316", "#5c4932", "#cbb688", 0.96),
    _normal("Maple Parchment", "Осінь", "#f8ece4", "#ecd7c9", "#b83c24", "#c96f24", "#331c17", "#63423a", "#cfa997", 0.96),
    _normal("Cinnamon Latte", "Осінь", "#f7efe6", "#e8d9c8", "#9c5628", "#755038", "#2f2118", "#5e493b", "#c7b19b", 0.96),
    _normal("Sunny October", "Осінь", "#f4eed8", "#e4dab8", "#786b18", "#b86c22", "#2c2818", "#595238", "#bfb288", 0.96),
    _normal("Deep Amber", "Осінь", "#21150f", "#342117", "#f7b74a", "#e08e45", "#fff3df", "#d6bfa5", "#63422e", 0.92),
    _normal("Crimson Maple", "Осінь", "#291313", "#401e1d", "#ff7d4d", "#f2b95c", "#ffefe8", "#d9b2a7", "#703632", 0.93),
    _normal("Spiced Espresso", "Осінь", "#1d1512", "#30231e", "#e09662", "#c7a56b", "#f7ece4", "#c9b3a5", "#594136", 0.92),
    _normal("Autumn Mist", "Осінь", "#1f1d1b", "#312d2a", "#e39a54", "#c9b073", "#f2ede8", "#bfb5ab", "#575049", 0.90),

    // Зима — 1-й ряд: 4 світлі, 2-й ряд: 4 темні (льодовиковий, срібло, сапфір, полярна ніч)
    _normal("Glacial Ice", "Зима", "#e8f4fa", "#d0e6f3", "#12639e", "#2888a8", "#122636", "#3d5a6e", "#95bdd4", 0.95),
    _normal("Snow Minimal", "Зима", "#f2f6fa", "#dee6f0", "#355d8a", "#527da6", "#1a2533", "#495a6e", "#adc0d1", 0.97),
    _normal("Frosty Morning", "Зима", "#e9f2f5", "#d3e3e9", "#127887", "#386f99", "#172930", "#455e68", "#9cb8c4", 0.95),
    _normal("Crystal Day", "Зима", "#eef0fa", "#dbdff2", "#4452b0", "#2a7cb0", "#1c213b", "#4b5375", "#aab2d4", 0.95),
    _normal("Polar Night", "Зима", "#0c1226", "#151f3d", "#b8dcff", "#ffd98a", "#f0f5ff", "#a4b6db", "#2e4170", 0.92),
    _normal("Northern Lights", "Зима", "#091926", "#11293b", "#4ef2c4", "#a78bfa", "#eafbf7", "#9cc4ce", "#254b61", 0.90),
    _normal("Arctic Frost", "Зима", "#0e1a29", "#182b42", "#7dd3fc", "#e0f2fe", "#f0f8ff", "#a8c5e0", "#355478", 0.91),
    _normal("Winter Pine", "Зима", "#0d1b18", "#162b26", "#f2c97d", "#5fd6a8", "#f4f7f2", "#aec4bc", "#2e4f46", 0.92),

    // Весна — 1-й ряд: 4 світлі, 2-й ряд: 4 темні (сакура, м'ята, бузок, весняний луг)
    _normal("Sakura Blossom", "Весна", "#fbf0f4", "#f1dce4", "#c23b70", "#4a7d5c", "#361f2b", "#664857", "#d4a9ba", 0.96),
    _normal("Fresh Mint", "Весна", "#e5f5ee", "#cde8dc", "#1d7d56", "#2b7d75", "#183328", "#426154", "#96c4b0", 0.95),
    _normal("Lilac Morning", "Весна", "#f0ecf9", "#e0d8f2", "#6946ad", "#994d8c", "#29213d", "#574c70", "#b7aad4", 0.95),
    _normal("Spring Meadow", "Весна", "#f1f6df", "#e0eac2", "#447524", "#a87c14", "#26331b", "#516142", "#b0bf88", 0.96),
    _normal("Night Sakura", "Весна", "#211924", "#342738", "#ff9ec2", "#a5d9b1", "#faf0f5", "#c9b5c4", "#5e4666", 0.92),
    _normal("Spring Rain", "Весна", "#0f241d", "#1b3b30", "#78ebaa", "#9be0d4", "#eafaf2", "#a3ccb8", "#336350", 0.90),
    _normal("Lilac Twilight", "Весна", "#1d172e", "#2f2647", "#d4a6ff", "#f2a2d4", "#f5efff", "#bfb2d9", "#54457a", 0.91),
    _normal("Nocturne Garden", "Весна", "#161c30", "#252e4a", "#ffa8b8", "#a6e38f", "#f2f4fc", "#b4bdd6", "#44527a", 0.92),

    // Літо — 1-й ряд: 4 світлі, 2-й ряд: 4 темні (середземномор'я, цитрус, корал, тропіки, захід)
    _normal("Mediterranean Breeze", "Літо", "#f7f1e1", "#eae0c5", "#0f6ab8", "#19828c", "#1c2b3a", "#4c5b69", "#c7ba99", 0.95),
    _normal("Citrus Fresh", "Літо", "#fcf5db", "#f0e4b6", "#cc5e0e", "#4c801c", "#302614", "#615236", "#cfbd82", 0.96),
    _normal("Coral Beach", "Літо", "#fbf3ee", "#f0dfd6", "#cf4638", "#147f85", "#33201d", "#664c47", "#d4b1a3", 0.96),
    _normal("Sunny Day", "Літо", "#eaf4fc", "#d4e7f7", "#1d66b5", "#b87b0e", "#1a2b3d", "#485e73", "#9ec0de", 0.95),
    _normal("Tropical Ocean", "Літо", "#07242e", "#0f3b4a", "#52f2dc", "#73d8ff", "#e4fcf9", "#9bccc7", "#256275", 0.89),
    _normal("Beach Sunset", "Літо", "#241226", "#3b1e3d", "#ff8c42", "#ff6b9d", "#fff0eb", "#d6b2c2", "#6e396b", 0.92),
    _normal("Firefly Night", "Літо", "#142116", "#223625", "#ede864", "#9be07b", "#f4f7e1", "#b7c7a9", "#426146", 0.91),
    _normal("Starry August", "Літо", "#0e1830", "#1a2b4f", "#ff8866", "#ffd166", "#f0f4fc", "#aebfd9", "#39507d", 0.91)
]

var gradientPresets = [
    // Cyber / Neon
    _gradient("Neon Fluxline", "Cyber / Neon", "#0c1117", "#202435", "#65ccec", "#e488e7", "#eaebf0", "#afb2c3", "#353b54", "#0d121a", "#171530", "#111524", 1.0, false),
    _gradient("Cyan Magenta Drive", "Cyber / Neon", "#0c0f16", "#222034", "#68d3e8", "#e77eb9", "#ebeaf0", "#b1afc2", "#383653", "#0c1018", "#21162e", "#131123", 1.0, false),
    _gradient("Acid Laser", "Cyber / Neon", "#0d150f", "#21312a", "#a7e265", "#62daba", "#ebefee", "#b1c1ba", "#384f45", "#0d1610", "#172a27", "#12201a", 1.0, false),
    _gradient("Electric Sakura", "Cyber / Neon", "#170e16", "#34222d", "#ec83b1", "#7bbaea", "#f0ebee", "#c2b0bb", "#533849", "#190e18", "#2f1720", "#24131e", 1.0, false),
    _gradient("Prism Circuit", "Cyber / Neon", "#0c0e17", "#242136", "#9b8aef", "#60dcd4", "#ebeaf0", "#b2afc3", "#3b3655", "#0d0e1a", "#231631", "#151225", 1.0, false),

    // Ice / Arctic
    _gradient("Aurora Iceflow", "Ice / Arctic", "#0c1317", "#203134", "#71deea", "#74dcb3", "#eaeff0", "#afc0c3", "#364f53", "#0c1419", "#162e2c", "#112124", 1.0, false),
    _gradient("Polar Horizon", "Ice / Arctic", "#edf0f4", "#f6f7f9", "#235da9", "#413dae", "#1f242e", "#3c4a5c", "#bdc4d1", "#edf0f4", "#dadeea", "#e4e8ef", 1.0, false),
    _gradient("Frozen Aurora", "Ice / Arctic", "#0c1615", "#203133", "#6fe2c3", "#7bbeea", "#eaeff0", "#afc0c2", "#364e52", "#0c1817", "#16232e", "#112023", 1.0, false),
    _gradient("Glacier Prism", "Ice / Arctic", "#edeff4", "#f7f8f9", "#2f43a7", "#237695", "#1f252d", "#3e495e", "#bdc5d1", "#edeff4", "#dce5eb", "#e5e9ef", 1.0, false),
    _gradient("Cryo Dawn", "Ice / Arctic", "#eef3f5", "#f8fafa", "#1c7482", "#2b66a1", "#1f2c2d", "#3c525c", "#bdcfd1", "#eef3f5", "#deebea", "#e6eff0", 1.0, false),

    // Ocean / Abyss
    _gradient("Abyss Current", "Ocean / Abyss", "#0a1116", "#1e2e33", "#58c8e4", "#6adcc5", "#eaeff0", "#aebfc4", "#334b53", "#0b1218", "#132c2d", "#0f1e22", 1.0, false),
    _gradient("Blue Trench", "Ocean / Abyss", "#0a0e17", "#1e2835", "#6ea5ed", "#7dcfe8", "#eaedf0", "#adb8c4", "#324255", "#0a0e19", "#14252e", "#0f1824", 1.0, false),
    _gradient("Biolume Tide", "Ocean / Abyss", "#0b1514", "#1f3133", "#67e0b7", "#6dc8e3", "#eaf0f0", "#afc2c3", "#345052", "#0b1716", "#14262d", "#102122", 1.0, false),
    _gradient("Atlantic Storm", "Ocean / Abyss", "#0f1418", "#252f34", "#83bed8", "#95d5da", "#ebeeef", "#b2bbc0", "#3c4a52", "#10151a", "#1b2a2e", "#151f24", 1.0, false),
    _gradient("Deep Reef", "Ocean / Abyss", "#0d1516", "#212d33", "#6ed8ca", "#e78895", "#ebeef0", "#b0bbc2", "#374851", "#0d1719", "#17202c", "#121d22", 1.0, false),

    // Midnight / Space
    _gradient("Nebula Passage", "Midnight / Space", "#0d0c16", "#272034", "#b08dec", "#e48bc0", "#eceaf0", "#b6afc2", "#403653", "#0e0c18", "#25162e", "#181123", 1.0, false),
    _gradient("Eventide Orbit", "Midnight / Space", "#0b0f16", "#202133", "#7aa7eb", "#b794e6", "#eaebf0", "#afb1c3", "#353853", "#0c1018", "#1a162e", "#111223", 1.0, false),
    _gradient("Cosmic Ribbon", "Midnight / Space", "#0d1017", "#232233", "#76c7e5", "#eaa171", "#ebebef", "#b1b1c1", "#3a3952", "#0e1019", "#1f182d", "#141323", 1.0, false),
    _gradient("Blackstar Halo", "Midnight / Space", "#0d0d11", "#23252c", "#a4acd6", "#89acc8", "#ececef", "#b3b6be", "#3a3e48", "#0e0e13", "#191d24", "#13151b", 1.0, false),
    _gradient("Lunar Plasma", "Midnight / Space", "#130d16", "#322232", "#d491e8", "#e8927d", "#efebef", "#c0b1c1", "#4f3951", "#150e18", "#2c1828", "#211322", 1.0, false),

    // Violet / Amethyst
    _gradient("Amethyst Veil", "Violet / Amethyst", "#130e18", "#2f2335", "#c090ea", "#e4a0db", "#eeebf0", "#bcb0c2", "#4b3954", "#140e1b", "#2d182f", "#1f1325", 1.0, false),
    _gradient("Violet Mirage", "Violet / Amethyst", "#110f18", "#242535", "#a794e6", "#79ced7", "#ebebef", "#b1b2c0", "#3b3c52", "#110f1a", "#1a1f2e", "#151624", 1.0, false),
    _gradient("Royal Nebula", "Violet / Amethyst", "#120c17", "#312035", "#c584eb", "#e788b4", "#efeaf0", "#bfafc3", "#4f3654", "#140c19", "#2f162d", "#211124", 1.0, false),
    _gradient("Plum Aurora", "Violet / Amethyst", "#180f17", "#34252f", "#e090c5", "#7fd2bc", "#efebee", "#c0b2bb", "#523c4a", "#1a1019", "#2e1b23", "#24151f", 1.0, false),
    _gradient("Orchid Nightfall", "Violet / Amethyst", "#110d18", "#2d2235", "#cb87e8", "#87a7e8", "#eeebf0", "#bbb0c2", "#483853", "#120e1a", "#2b172f", "#1d1324", 1.0, false),

    // Crimson / Ruby
    _gradient("Ruby Horizon", "Crimson / Ruby", "#180d0f", "#352221", "#ea7b8e", "#eaa77b", "#f0ebea", "#c2b0b0", "#543837", "#1a0e10", "#2e1c17", "#241312", 1.0, false),
    _gradient("Blood Aurora", "Crimson / Ruby", "#170c0f", "#33212a", "#e7748b", "#b492e7", "#f0ebed", "#c2b0b9", "#513745", "#190d10", "#2c1827", "#22121b", 1.0, false),
    _gradient("Scarlet Ember", "Crimson / Ruby", "#180e0d", "#352721", "#eb846f", "#ebba6f", "#f0ecea", "#c2b5af", "#544037", "#1b0f0d", "#2e2217", "#251812", 1.0, false),
    _gradient("Carmine Plasma", "Crimson / Ruby", "#170d11", "#34222e", "#e77ea1", "#79c6e2", "#f0ebee", "#c2b0bc", "#53374a", "#1a0d13", "#2e182c", "#24121e", 1.0, false),
    _gradient("Rose Inferno", "Crimson / Ruby", "#190f12", "#352324", "#e7889b", "#e3b178", "#efebeb", "#c1b1b1", "#533a3a", "#1b0f13", "#2e1f19", "#251414", 1.0, false),

    // Emerald / Forest
    _gradient("Emerald Aurora", "Emerald / Forest", "#0c1512", "#203228", "#60dcab", "#84d770", "#ebf0ed", "#b0c2b8", "#365042", "#0c1813", "#172a1c", "#112118", 1.0, false),
    _gradient("Forest Mist", "Emerald / Forest", "#edf3ef", "#f6f8f7", "#25764b", "#2a847b", "#202c26", "#3e5447", "#bfcfc7", "#edf3ef", "#ddeae5", "#e5eeea", 1.0, false),
    _gradient("Jade Current", "Emerald / Forest", "#0b1614", "#203332", "#5ad8bb", "#72d58f", "#eaf0f0", "#afc2c2", "#355251", "#0c1815", "#16292c", "#112221", 1.0, false),
    _gradient("Malachite Night", "Emerald / Forest", "#0c1510", "#20322c", "#5cd699", "#6ecad8", "#ebf0ee", "#b0c2bc", "#365048", "#0c1811", "#162a28", "#11211c", 1.0, false),
    _gradient("Viridian Glow", "Emerald / Forest", "#0c1613", "#213228", "#58dab7", "#add770", "#ebf0ed", "#b0c2b8", "#375142", "#0c1915", "#182a1b", "#122118", 1.0, false),

    // Amber / Gold
    _gradient("Golden Dusk", "Amber / Gold", "#17130d", "#342a22", "#eac366", "#e59776", "#f0edeb", "#c2b8b0", "#524438", "#19150e", "#2d1f17", "#231a12", 1.0, false),
    _gradient("Amber Horizon", "Amber / Gold", "#17120d", "#342e22", "#ebb65c", "#75d1bf", "#f0eeeb", "#c2bcb0", "#524938", "#1a140d", "#2c2818", "#231e12", 1.0, false),
    _gradient("Brass Ember", "Amber / Gold", "#17140f", "#322c25", "#d5ba7b", "#d79979", "#efedeb", "#bfb9b2", "#50473c", "#191610", "#2c221b", "#221c15", 1.0, false),
    _gradient("Topaz Night", "Amber / Gold", "#17120c", "#332821", "#e9b15d", "#91a2e8", "#f0eceb", "#c2b7b0", "#514137", "#19130d", "#2c1c18", "#221812", 1.0, false),
    _gradient("Solar Furnace", "Amber / Gold", "#18100c", "#352a21", "#ec9f65", "#edcb6e", "#f0edea", "#c2b8af", "#544437", "#1a110d", "#2e2617", "#241a12", 1.0, false),

    // Graphite / Industrial
    _gradient("Titanium Sheen", "Graphite / Industrial", "#eef0f2", "#f6f7f8", "#326186", "#485d99", "#22272b", "#434c54", "#c1c8cd", "#eef0f2", "#dee4e7", "#e6eaec", 1.0, false),
    _gradient("Carbon Aurora", "Graphite / Industrial", "#0f1314", "#252a2e", "#80d0c6", "#9e95da", "#ecedef", "#b3b9be", "#3d444b", "#101416", "#1b1e27", "#161a1e", 1.0, false),
    _gradient("Gunmetal Ice", "Graphite / Industrial", "#101416", "#262b31", "#8bc2da", "#98b1cd", "#ecedef", "#b3b8be", "#3e444e", "#111518", "#1c202a", "#171b21", 1.0, false),
    _gradient("Chrome Night", "Graphite / Industrial", "#0f1214", "#242c2e", "#a4cedf", "#70c5d7", "#eceeef", "#b3bcbe", "#3c484b", "#0f1315", "#1a2627", "#151c1e", 1.0, false),
    _gradient("Steel Ember", "Graphite / Industrial", "#161211", "#302b27", "#d7a18e", "#8eb4cc", "#efedec", "#beb8b3", "#4d453f", "#181312", "#29241e", "#201b18", 1.0, false),

    // Synthwave / Future
    _gradient("Synth Sunset", "Synthwave / Future", "#150d18", "#352234", "#ea7bba", "#eba16f", "#f0ebf0", "#c2b0c1", "#533853", "#160e1a", "#2f1726", "#241324", 1.0, false),
    _gradient("Retro Wavefront", "Synthwave / Future", "#0d0e17", "#242135", "#78a7ed", "#ea86cc", "#ebeaf0", "#b2afc2", "#3b3754", "#0d0f1a", "#21162f", "#151224", 1.0, false),
    _gradient("VHS Aurora", "Synthwave / Future", "#181016", "#312533", "#e28daf", "#79d7cb", "#efebef", "#beb2bf", "#4e3c50", "#1a1018", "#251b2c", "#211623", 1.0, false),
    _gradient("Arcade Horizon", "Synthwave / Future", "#0c0e17", "#212035", "#779fee", "#c38eeb", "#eaeaf0", "#afaec3", "#363555", "#0c0f1a", "#1d1630", "#121125", 1.0, false),
    _gradient("Future Pulse", "Synthwave / Future", "#0b1516", "#1f2d33", "#5ce0ca", "#7aa3eb", "#eaeef0", "#afbcc3", "#354852", "#0c1718", "#15202d", "#111c22", 1.0, false)
]
