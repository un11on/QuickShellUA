#!/usr/bin/env python3
"""
QuickShellUA Command Palette on-demand power providers (0.0% idle CPU/GPU).

Subcommands:
  proc <query>       — list/filter processes from /proc + listening TCP/UDP ports
  ssh <query>        — parse ~/.ssh/config hosts (no wildcards)
  docker <query>     — list containers via `docker ps -a --format json`
  svc <query>        — list user systemd services via `systemctl --user`
  kill <pid> <sig>   — send SIGTERM (15) or SIGKILL (9) to a process
  renice <pid>       — renice +10 a process
"""

from __future__ import annotations

import json
import os
import re
import shutil
import signal
import subprocess
import sys
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
SHELL_DIR = SCRIPT_DIR.parent


def resolve_config_dir() -> Path:
    """Resolve QuickShellUA config directory (`QSUA_CONFIG_DIR` -> legacy `SHELL_DIR` / XDG)."""
    override = os.environ.get("QSUA_CONFIG_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    imm = os.environ.get("QSUA_IMMUTABLE", "").strip().lower() in ("1", "true")
    if imm or str(SHELL_DIR).startswith(("/nix/store/", "/usr/")):
        xdg_cfg = os.environ.get("XDG_CONFIG_HOME", "").strip()
        base = Path(xdg_cfg).expanduser() if xdg_cfg else (Path.home() / ".config")
        return base / "quickshellua"
    return SHELL_DIR


def emit(payload: dict[str, Any]) -> None:
    print(json.dumps(payload, ensure_ascii=False))


def _load_listening_ports() -> dict[int, list[tuple[int, str]]]:
    """Return {socket_inode: [(port, proto), ...]} from /proc/net/{tcp,tcp6,udp,udp6}."""
    inode_map: dict[int, list[tuple[int, str]]] = {}
    sources = (
        ("/proc/net/tcp", "tcp", "0A"),
        ("/proc/net/tcp6", "tcp6", "0A"),
        ("/proc/net/udp", "udp", "07"),
        ("/proc/net/udp6", "udp6", "07"),
    )
    for path, proto, listen_state in sources:
        try:
            with open(path, "r", encoding="utf-8", errors="ignore") as f:
                next(f, None)
                for line in f:
                    parts = line.split()
                    if len(parts) < 10:
                        continue
                    local_addr = parts[1]
                    state = parts[3]
                    if state != listen_state:
                        continue
                    try:
                        port_hex = local_addr.split(":", 1)[1]
                        port = int(port_hex, 16)
                        inode = int(parts[9])
                    except Exception:
                        continue
                    if port > 0 and inode > 0:
                        inode_map.setdefault(inode, []).append((port, proto))
        except OSError:
            continue
    return inode_map


def cmd_proc(query: str) -> None:
    q = query.strip().lower()
    port_filter: int | None = None
    if q.startswith(":"):
        p_str = q[1:].strip()
        if p_str.isdigit():
            port_filter = int(p_str)
    elif q.isdigit():
        pass

    inode_ports = _load_listening_ports()
    page_size = os.sysconf("SC_PAGE_SIZE")
    my_uid = os.getuid()
    results: list[dict[str, Any]] = []

    try:
        entries = os.listdir("/proc")
    except OSError as exc:
        emit({"ok": False, "error": str(exc), "items": []})
        return

    for entry in entries:
        if not entry.isdigit():
            continue
        pid = int(entry)
        pdir = f"/proc/{pid}"
        try:
            st = os.stat(pdir)
            if st.st_uid != my_uid and my_uid != 0:
                continue
            with open(f"{pdir}/comm", "r", encoding="utf-8", errors="replace") as f:
                comm = f.read().strip()
            with open(f"{pdir}/cmdline", "rb") as f:
                raw_cmd = f.read(512)
            cmdline = raw_cmd.replace(b"\x00", b" ").decode("utf-8", errors="replace").strip()
            rss_mib = 0.0
            try:
                with open(f"{pdir}/statm", "r", encoding="utf-8") as f:
                    statm_parts = f.read().split()
                    if len(statm_parts) >= 2:
                        rss_mib = round(int(statm_parts[1]) * page_size / (1024 * 1024), 1)
            except OSError:
                pass
        except OSError:
            continue

        # Map listening sockets owned by this PID
        ports: list[int] = []
        if inode_ports:
            try:
                for fd_name in os.listdir(f"{pdir}/fd"):
                    try:
                        target = os.readlink(f"{pdir}/fd/{fd_name}")
                    except OSError:
                        continue
                    if target.startswith("socket:[") and target.endswith("]"):
                        try:
                            inode = int(target[8:-1])
                        except ValueError:
                            continue
                        for port, _proto in inode_ports.get(inode, ()):
                            if port not in ports:
                                ports.append(port)
            except OSError:
                pass
        ports.sort()

        # Filter matching
        score = 0
        if port_filter is not None:
            if any(p == port_filter for p in ports):
                score = 1000
            elif any(str(p).startswith(str(port_filter)) for p in ports):
                score = 800
            else:
                continue
        elif q.startswith(":"):
            if not ports:
                continue
            score = 700
        elif q == "":
            score = 500 + (200 if ports else 0) + min(199, int(rss_mib))
        else:
            pid_s = str(pid)
            comm_l = comm.lower()
            cmd_l = cmdline.lower()
            if pid_s == q:
                score = 1000
            elif comm_l == q:
                score = 950
            elif comm_l.startswith(q):
                score = 900
            elif q in comm_l:
                score = 800
            elif q in cmd_l:
                score = 650
            elif any(str(p) == q for p in ports):
                score = 980
            else:
                continue

        results.append(
            {
                "pid": pid,
                "name": comm or cmdline.split(" ", 1)[0] or str(pid),
                "cmd": (cmdline or comm)[:160],
                "rssMiB": rss_mib,
                "ports": ports[:6],
                "score": score,
            }
        )

    results.sort(key=lambda r: (-r["score"], -r["rssMiB"], r["name"].lower()))
    emit({"ok": True, "items": results[:25]})


def cmd_ssh(query: str) -> None:
    cfg = Path.home() / ".ssh" / "config"
    if not cfg.is_file():
        emit({"ok": True, "items": [], "notice": "no_ssh_config"})
        return

    q = query.strip().lower()
    hosts: list[dict[str, str]] = []
    cur_aliases: list[str] = []
    cur_hostname = ""
    cur_user = ""
    cur_port = ""

    def flush() -> None:
        for alias in cur_aliases:
            if any(ch in alias for ch in ("*", "?", "!")):
                continue
            hosts.append(
                {
                    "host": alias,
                    "hostName": cur_hostname or alias,
                    "user": cur_user,
                    "port": cur_port,
                }
            )

    try:
        for raw_line in cfg.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw_line.split("#", 1)[0].strip()
            if not line:
                continue
            m = re.match(r"^([A-Za-z]+)\s+(.+)$", line)
            if not m:
                continue
            key, val = m.group(1).lower(), m.group(2).strip()
            if key == "host":
                flush()
                cur_aliases = val.split()
                cur_hostname = ""
                cur_user = ""
                cur_port = ""
            elif key == "hostname":
                cur_hostname = val
            elif key == "user":
                cur_user = val
            elif key == "port":
                cur_port = val
        flush()
    except OSError as exc:
        emit({"ok": False, "error": str(exc), "items": []})
        return

    filtered = []
    seen = set()
    for h in hosts:
        if h["host"] in seen:
            continue
        seen.add(h["host"])
        hay = f"{h['host']} {h['hostName']} {h['user']}".lower()
        if not q or q in hay:
            filtered.append(h)

    emit({"ok": True, "items": filtered[:25]})


def cmd_docker(query: str) -> None:
    if not shutil.which("docker"):
        emit({"ok": False, "error": "docker_not_installed", "items": []})
        return
    try:
        res = subprocess.run(
            ["docker", "ps", "-a", "--format", "json"],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
    except Exception as exc:
        emit({"ok": False, "error": str(exc), "items": []})
        return

    if res.returncode != 0:
        err = (res.stderr or "docker_unavailable").strip().splitlines()
        emit({"ok": False, "error": err[0] if err else "docker_unavailable", "items": []})
        return

    q = query.strip().lower()
    items: list[dict[str, Any]] = []
    for line in res.stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        name = str(obj.get("Names") or "").lstrip("/")
        image = str(obj.get("Image") or "")
        state = str(obj.get("State") or "").lower()
        status = str(obj.get("Status") or "")
        cid = str(obj.get("ID") or "")[:12]
        hay = f"{name} {image} {state} {cid}".lower()
        if q and q not in hay:
            continue
        items.append(
            {
                "id": cid,
                "name": name or cid,
                "image": image,
                "state": state,
                "status": status,
                "running": state == "running",
            }
        )

    items.sort(key=lambda c: (0 if c["running"] else 1, c["name"].lower()))
    emit({"ok": True, "items": items[:25]})


def cmd_svc(query: str) -> None:
    if not shutil.which("systemctl"):
        emit({"ok": False, "error": "systemctl_missing", "items": []})
        return
    try:
        res = subprocess.run(
            [
                "systemctl",
                "--user",
                "list-units",
                "--type=service",
                "--all",
                "--output=json",
                "--no-pager",
            ],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
    except Exception as exc:
        emit({"ok": False, "error": str(exc), "items": []})
        return

    if res.returncode != 0:
        err = (res.stderr or "systemctl_failed").strip().splitlines()
        emit({"ok": False, "error": err[0] if err else "systemctl_failed", "items": []})
        return

    try:
        raw_list = json.loads(res.stdout or "[]")
    except Exception as exc:
        emit({"ok": False, "error": str(exc), "items": []})
        return

    q = query.strip().lower()
    items: list[dict[str, Any]] = []
    for u in raw_list:
        unit = str(u.get("unit") or "")
        desc = str(u.get("description") or "")
        active = str(u.get("active") or "")
        sub = str(u.get("sub") or "")
        if not unit:
            continue
        hay = f"{unit} {desc} {active} {sub}".lower()
        if q and q not in hay:
            continue
        items.append(
            {
                "unit": unit,
                "description": desc,
                "active": active,
                "sub": sub,
                "running": active == "active",
            }
        )

    items.sort(key=lambda s: (0 if s["running"] else 1, s["unit"].lower()))
    emit({"ok": True, "items": items[:30]})


def cmd_kill(pid_s: str, sig_s: str) -> None:
    try:
        pid = int(pid_s)
        sig = signal.SIGKILL if sig_s in ("9", "kill", "SIGKILL") else signal.SIGTERM
        os.kill(pid, sig)
        emit({"ok": True, "pid": pid, "signal": sig.name})
    except Exception as exc:
        emit({"ok": False, "error": str(exc)})


def cmd_renice(pid_s: str) -> None:
    try:
        pid = int(pid_s)
        res = subprocess.run(
            ["renice", "-n", "10", "-p", str(pid)],
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
        if res.returncode == 0:
            emit({"ok": True, "pid": pid})
        else:
            emit({"ok": False, "error": (res.stderr or "renice failed").strip()})
    except Exception as exc:
        emit({"ok": False, "error": str(exc)})


def main() -> None:
    if len(sys.argv) < 2:
        emit({"ok": False, "error": "missing_command"})
        return
    cmd = sys.argv[1]
    arg = sys.argv[2] if len(sys.argv) >= 3 else ""
    if cmd == "proc":
        cmd_proc(arg)
    elif cmd == "ssh":
        cmd_ssh(arg)
    elif cmd == "docker":
        cmd_docker(arg)
    elif cmd == "svc":
        cmd_svc(arg)
    elif cmd == "kill":
        cmd_kill(arg, sys.argv[3] if len(sys.argv) >= 4 else "15")
    elif cmd == "renice":
        cmd_renice(arg)
    else:
        emit({"ok": False, "error": f"unknown_command: {cmd}"})


if __name__ == "__main__":
    main()
