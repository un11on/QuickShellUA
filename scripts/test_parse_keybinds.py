#!/usr/bin/env python3
"""Unit tests for multi-compositor keybind parsing in scripts/parse_keybinds.py."""

import tempfile
import unittest
from pathlib import Path

import parse_keybinds as pk


class TestParseKeybinds(unittest.TestCase):
    def test_niri_kdl_binds(self):
        sample = """
input {
    keyboard {
        xkb { layout "us,ua"; }
    }
}

binds {
    // Launcher
    Mod+D hotkey-overlay-title="Command Palette" { spawn "quickshell" "ipc" "call" "palette" "toggle"; }
    Mod+Shift+S {
        spawn "quickshell" "ipc" "call" "shot" "open" "region";
    }
    Mod+Q repeat=false { close-window; }
    XF86AudioRaiseVolume allow-when-locked=true { spawn "wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "5%+"; }
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp) / "config.kdl"
            cfg.write_text(sample, encoding="utf-8")
            binds = pk.parse_niri_binds([cfg])

        by_combo = {" + ".join(b["keys"]): b for b in binds}
        self.assertIn("Super + D", by_combo)
        self.assertEqual(by_combo["Super + D"]["desc"], "Command Palette")
        self.assertIn("palette toggle", by_combo["Super + D"]["cmd"])
        self.assertIn("Super + Shift + S", by_combo)
        self.assertEqual(by_combo["Super + Shift + S"]["category"], "screenshots")
        self.assertIn("Super + Q", by_combo)
        self.assertIn("Vol +", by_combo)

    def test_sway_binds_with_vars_and_include(self):
        main_cfg = """
set $mod Mod4
set $ipc quickshell ipc call
bindsym $mod+d exec $ipc palette toggle
include extra.conf
"""
        extra_cfg = """
bindsym --locked XF86AudioMute exec wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
bindsym $mod+Shift+s exec $ipc shot open region
"""
        with tempfile.TemporaryDirectory() as tmp:
            main_p = Path(tmp) / "config"
            extra_p = Path(tmp) / "extra.conf"
            main_p.write_text(main_cfg, encoding="utf-8")
            extra_p.write_text(extra_cfg, encoding="utf-8")

            files = pk.collect_sway_files(main_p)
            self.assertEqual(len(files), 2)
            binds = pk.parse_sway_binds(files)

        by_combo = {" + ".join(b["keys"]): b for b in binds}
        self.assertIn("Super + D", by_combo)
        self.assertIn("quickshell ipc call palette toggle", by_combo["Super + D"]["cmd"])
        self.assertIn("Mute", by_combo)
        self.assertIn("Super + Shift + S", by_combo)

    def test_hypr_code_workspace_aliases(self):
        self.assertEqual(pk.split_combo("SUPER + code:10"), ["Super", "1"])
        self.assertEqual(pk.split_combo("SUPER SHIFT + code:19"), ["Super", "Shift", "0"])


if __name__ == "__main__":
    unittest.main()
