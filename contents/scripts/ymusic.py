#!/usr/bin/env python3
import argparse
import fcntl
import hashlib
import json
import os
import random
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

CACHE_DIR = os.path.expanduser("~/.cache/com.dbulia.yandexmusic")
STATE_FILE = os.path.join(CACHE_DIR, "state.json")
LOCK_FILE = os.path.join(CACHE_DIR, "state.lock")
DIAG_FILE = os.path.join(CACHE_DIR, "diagnostics.log")
DIAG_MAX_BYTES = 512 * 1024
DIAG_MAX_LINES = 2000
CACHE_FILE = os.path.join(CACHE_DIR, "cache.json")
FADE_GEN_FILE = os.path.join(CACHE_DIR, "fade.gen")
DAEMON_LOCK_FILE = os.path.join(CACHE_DIR, "daemon.lock")
DAEMON_TICK_INTERVAL = 1.0
DAEMON_IDLE_EXIT = 1800.0
ADVANCE_RETRY_COOLDOWN = 20.0  # пауза после неудачного перехода, чтобы не крутить волну каждые 2 с
MPV_SOCKS = [
    f"/tmp/ymusic_mpv_{os.getuid()}_0.sock",
    f"/tmp/ymusic_mpv_{os.getuid()}_1.sock",
]
ACTIVE_SOCK = MPV_SOCKS[0]
YM_API = "https://api.music.yandex.net"

MPRIS_PATH = "/org/mpris/MediaPlayer2"
PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"

# Эквалайзер: параметрические пресеты (mpv/ffmpeg equalizer, каскад пикингов).
# Каждая полоса: (частота Гц, добротность Q, усиление в дБ).
# Заметная, но музыкальная коррекция: ±2…5 дБ, широкие Q, без экстремальных подъёмов.
EQ_GAIN_MIN = -8.0
EQ_GAIN_MAX = 8.0
EQ_PRESETS = {
    "off": {"label": "Выключен", "bands": None},
    "bass": {"label": "Больше баса", "bands": [
        (65.0, 0.8, 5.0), (130.0, 0.9, 3.5), (280.0, 1.0, -2.0),
    ]},
    "pop": {"label": "Поп", "bands": [
        (85.0, 0.9, 3.0), (280.0, 1.0, -2.5), (1800.0, 1.0, 1.5),
        (4500.0, 0.9, 3.0), (10000.0, 0.8, 2.0),
    ]},
    "rock": {"label": "Рок", "bands": [
        (75.0, 0.9, 4.0), (220.0, 1.0, -3.0), (1400.0, 1.0, 2.0),
        (3500.0, 0.9, 4.0), (8000.0, 0.9, 2.0),
    ]},
    "voice": {"label": "Голос", "bands": [
        (100.0, 0.9, -3.0), (300.0, 1.0, -4.0), (2600.0, 1.0, 4.0),
        (6000.0, 0.9, 2.0),
    ]},
    "soft": {"label": "Мягко", "bands": [
        (110.0, 0.8, 2.0), (400.0, 1.0, -2.0), (3500.0, 0.9, -4.0),
        (9000.0, 0.8, -5.0),
    ]},
}
EQ_PRESET_ORDER = ["off", "bass", "pop", "rock", "voice", "soft"]
EQ_FILTER_LABEL = "@ym_eq"

MOOD_ENERGY_MAP = {
    "user:onyourwave": "all",
    "mood:energetic": "active",
    "mood:happy": "fun",
    "mood:calm": "calm",
    "mood:sad": "sad",
}


def _ensure_cache_dir() -> None:
    os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
    try:
        os.chmod(CACHE_DIR, 0o700)
    except Exception:
        pass


def diag(event: str, **fields) -> None:
    """Append a bounded JSON diagnostics record. Never raises, never logs tokens."""
    try:
        rec = {"ts": round(time.time(), 3), "pid": os.getpid(), "event": event}
        rec.update(fields)
        line = json.dumps(rec, ensure_ascii=False, separators=(",", ":")) + "\n"
        _ensure_cache_dir()
        fd = os.open(DIAG_FILE, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            os.chmod(DIAG_FILE, 0o600)
        except Exception:
            pass
        with os.fdopen(fd, "r+", encoding="utf-8") as f:
            fcntl.flock(f.fileno(), fcntl.LOCK_EX)
            try:
                f.seek(0, os.SEEK_END)
                f.write(line)
                f.flush()
                if f.tell() > DIAG_MAX_BYTES:
                    f.seek(0)
                    lines = f.read().splitlines(keepends=True)
                    kept = lines[-DIAG_MAX_LINES:]
                    f.seek(0)
                    f.truncate()
                    f.writelines(kept)
                    f.flush()
            finally:
                fcntl.flock(f.fileno(), fcntl.LOCK_UN)
    except Exception:
        pass


def _diag_argv(argv: list[str]) -> list[str]:
    out = []
    skip = False
    for i, arg in enumerate(argv):
        if skip:
            skip = False
            continue
        if arg.startswith("--token="):
            out.append("--token=<redacted>")
            continue
        if arg == "--token" and i + 1 < len(argv):
            out.append("--token=<redacted>")
            skip = True
            continue
        out.append(arg if len(arg) <= 80 else arg[:80] + "...")
    return out


def cache_get(key: str, ttl: float):
    try:
        with open(CACHE_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        item = data.get(key) if isinstance(data, dict) else None
        if not isinstance(item, dict):
            return False, None
        if time.time() - float(item.get("ts", 0) or 0) > ttl:
            return False, None
        return True, item.get("value")
    except Exception:
        return False, None


def cache_set(key: str, value) -> None:
    tmp = None
    try:
        _ensure_cache_dir()
        data = {}
        try:
            with open(CACHE_FILE, "r", encoding="utf-8") as f:
                loaded = json.load(f)
                if isinstance(loaded, dict):
                    data = loaded
        except Exception:
            pass
        data[key] = {"ts": time.time(), "value": value}
        tmp = f"{CACHE_FILE}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        os.chmod(tmp, 0o600)
        os.replace(tmp, CACHE_FILE)
        tmp = None
    except Exception:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except Exception:
                pass


def cache_clear(key: str) -> None:
    try:
        with open(CACHE_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict) and key in data:
            del data[key]
            tmp = f"{CACHE_FILE}.{os.getpid()}.tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False)
            os.chmod(tmp, 0o600)
            os.replace(tmp, CACHE_FILE)
    except Exception:
        pass


def _write_fade_gen(token: str) -> None:
    tmp = None
    try:
        _ensure_cache_dir()
        tmp = f"{FADE_GEN_FILE}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(token)
        os.chmod(tmp, 0o600)
        os.replace(tmp, FADE_GEN_FILE)
        tmp = None
    except Exception:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except Exception:
                pass


def _fade_gen_current(token: str) -> bool:
    if not token:
        return True
    try:
        with open(FADE_GEN_FILE, "r", encoding="utf-8") as f:
            return f.read().strip() == token
    except Exception:
        return False


_QDBUS_BIN: str | None = None


def qdbus_bin() -> str | None:
    global _QDBUS_BIN
    if _QDBUS_BIN is None:
        _QDBUS_BIN = shutil.which("qdbus6") or shutil.which("qdbus-qt6") or shutil.which("qdbus") or ""
    return _QDBUS_BIN or None


def _safe_int(value, default: int = 0) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def _safe_float(value, default: float = 0.0) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def run_cmd(cmd: list[str], timeout: float = 2.0) -> tuple[int, str]:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return res.returncode, res.stdout.strip()
    except Exception:
        return 1, ""


def load_state() -> dict:
    try:
        if os.path.exists(STATE_FILE):
            with open(STATE_FILE, "r", encoding="utf-8") as f:
                data = json.load(f)
                return data if isinstance(data, dict) else {}
    except Exception:
        pass
    return {}


def save_state(state: dict) -> None:
    tmp = None
    try:
        _ensure_cache_dir()
        tmp = f"{STATE_FILE}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(state, f, ensure_ascii=False)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, STATE_FILE)
        tmp = None
    except Exception as exc:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except Exception:
                pass
        diag("state_save_error", err=type(exc).__name__)


def acquire_state_lock(wait: float = 0.0):
    started = time.time()
    deadline = started + max(0.0, wait)
    attempts = 0
    while True:
        attempts += 1
        handle = None
        try:
            _ensure_cache_dir()
            fd = os.open(LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o600)
            try:
                os.chmod(LOCK_FILE, 0o600)
            except Exception:
                pass
            handle = os.fdopen(fd, "r+")
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            if wait > 0:
                diag("lock_acquired", wait=wait, waited_ms=int((time.time() - started) * 1000), attempts=attempts)
            return handle
        except Exception:
            if handle is not None:
                try:
                    handle.close()
                except Exception:
                    pass
            if time.time() >= deadline:
                diag("lock_failed", wait=wait, waited_ms=int((time.time() - started) * 1000), attempts=attempts)
                return None
            time.sleep(0.05)


def release_state_lock(handle) -> None:
    if handle is None:
        return
    try:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
    except Exception:
        pass
    try:
        handle.close()
    except Exception:
        pass


_MPV_CONNS: dict[str, dict] = {}
_MPV_REQ_ID = 0


def _close_mpv_conn(target: str) -> None:
    conn = _MPV_CONNS.pop(target, None)
    if conn:
        try:
            conn["sock"].close()
        except Exception:
            pass


def mpv_ipc(command: list, sock: str | None = None) -> dict | None:
    global _MPV_REQ_ID
    target = sock or ACTIVE_SOCK
    name = str(command[0]) if command else ""
    if len(command) > 1 and name in ("get_property", "set_property"):
        name += ":" + str(command[1])
    if not os.path.exists(target):
        _close_mpv_conn(target)
        diag("mpv_ipc_missing", cmd=name, sock=os.path.basename(target))
        return None
    started = time.time()
    try:
        conn = _MPV_CONNS.get(target)
        if conn is None:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(1.0)
            try:
                s.connect(target)
            except Exception:
                s.close()
                raise
            conn = {"sock": s, "buf": b""}
            _MPV_CONNS[target] = conn
        s = conn["sock"]
        _MPV_REQ_ID += 1
        req_id = _MPV_REQ_ID
        payload = (json.dumps({"command": command, "request_id": req_id}) + "\n").encode("utf-8")
        s.sendall(payload)
        deadline = time.time() + 1.0
        while True:
            buf = conn.get("buf", b"")
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                conn["buf"] = buf
                if not line.strip():
                    continue
                msg = json.loads(line.decode("utf-8", errors="replace"))
                if not isinstance(msg, dict):
                    continue
                if msg.get("request_id") == req_id:
                    dur = time.time() - started
                    if dur >= 0.3:
                        diag("mpv_ipc_slow", cmd=name, dur_ms=int(dur * 1000), sock=os.path.basename(target))
                    return msg
                if "event" in msg:
                    continue
                if "error" in msg and msg.get("request_id") is None:
                    return msg
            remaining = deadline - time.time()
            if remaining <= 0:
                raise TimeoutError("mpv ipc timeout")
            s.settimeout(remaining)
            chunk = s.recv(4096)
            if not chunk:
                raise ConnectionError("mpv ipc closed")
            conn["buf"] += chunk
    except Exception as exc:
        _close_mpv_conn(target)
        diag("mpv_ipc_error", cmd=name, err=type(exc).__name__,
             dur_ms=int((time.time() - started) * 1000), sock=os.path.basename(target))
        return None


def ensure_mpv(initial_vol: float = 0.7, sock: str | None = None, eq_preset: str = "off") -> bool:
    target = sock or ACTIVE_SOCK
    if mpv_ipc(["get_property", "pid"], sock=target) is not None:
        return True
    try:
        if os.path.exists(target):
            os.unlink(target)
    except Exception:
        pass
    try:
        cmd = [
            "mpv",
            "--no-video",
            "--idle=yes",
            "--really-quiet",
            "--audio-display=no",
            f"--volume={int(round(initial_vol * 100))}",
            f"--input-ipc-server={target}",
        ]
        subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        for _ in range(25):
            time.sleep(0.08)
            if mpv_ipc(["get_property", "pid"], sock=target) is not None:
                apply_eq_to_sock(eq_preset, sock=target)
                return True
    except Exception:
        pass
    return False


def mpv_prop(name: str, default=None, sock: str | None = None):
    res = mpv_ipc(["get_property", name], sock=sock)
    if res and res.get("error") == "success":
        return res.get("data", default)
    return default


def eq_preset_id(state: dict) -> str:
    pid = str(state.get("eqPreset", "off") or "off")
    return pid if pid in EQ_PRESETS else "off"


def eq_filter_for_preset(preset_id: str) -> str | None:
    preset = EQ_PRESETS.get(preset_id) or EQ_PRESETS["off"]
    bands = preset.get("bands")
    if not bands:
        return None
    parts = []
    for freq, q, gain in bands:
        g = max(EQ_GAIN_MIN, min(EQ_GAIN_MAX, float(gain)))
        parts.append(f"equalizer=f={float(freq):g}:t=q:w={float(q):g}:g={g:g}")
    return f"{EQ_FILTER_LABEL}:" + ",".join(parts)


def eq_af_arg(preset_id: str) -> str | None:
    filt = eq_filter_for_preset(preset_id)
    return filt if filt else None


def apply_eq_to_sock(preset_id: str, sock: str | None = None) -> bool:
    target = sock or ACTIVE_SOCK
    filt = eq_filter_for_preset(preset_id)
    # set_property af полностью заменяет цепочку — фильтры не накапливаются при смене пресета.
    res = mpv_ipc(["set_property", "af", filt or ""], sock=target)
    ok = bool(res and res.get("error") == "success")
    if not ok:
        mpv_ipc(["set_property", "af", ""], sock=target)
        diag("eq_apply_error", preset=preset_id, sock=os.path.basename(target), err=(res or {}).get("error"))
    return ok


def apply_eq_to_all(state: dict) -> None:
    pid = eq_preset_id(state)
    for sock in MPV_SOCKS:
        if mpv_ipc(["get_property", "pid"], sock=sock) is not None:
            apply_eq_to_sock(pid, sock=sock)


def _flatpak_app_installed(app_id: str) -> bool:
    # Cheap path checks first (avoid calling flatpak every status refresh)
    for base in (os.path.expanduser("~/.local/share/flatpak/exports/bin"),
                 "/var/lib/flatpak/exports/bin"):
        if os.path.exists(os.path.join(base, app_id)):
            return True
    flatpak = shutil.which("flatpak")
    if not flatpak:
        return False
    try:
        res = subprocess.run(
            [flatpak, "info", "--show-commit", app_id],
            capture_output=True, text=True, timeout=1.5,
        )
        return res.returncode == 0
    except Exception:
        return False


def system_eq_info(force: bool = False) -> dict:
    if not force:
        ok, cached = cache_get("system_eq", 60.0)
        if ok and isinstance(cached, dict):
            return cached
    candidates = [
        ("Easy Effects", ["easyeffects"]),
        ("PulseEffects", ["pulseeffects"]),
        ("JamesDSP", ["jamesdsp"]),
    ]
    for name, cmd in candidates:
        path = shutil.which(cmd[0])
        if path:
            info = {
                "available": True,
                "name": name,
                "cmd": [path],
                "installHint": "",
            }
            cache_set("system_eq", info)
            return info

    # Flatpak fallback (only if native app not found)
    if _flatpak_app_installed("com.github.wwmm.easyeffects"):
        flatpak = shutil.which("flatpak")
        if flatpak:
            info = {
                "available": True,
                "name": "Easy Effects (Flatpak)",
                "cmd": [flatpak, "run", "com.github.wwmm.easyeffects"],
                "installHint": "",
            }
            cache_set("system_eq", info)
            return info

    info = {
        "available": False,
        "name": "Easy Effects",
        "cmd": [],
        "installHint": (
            "Системный эквалайзер не найден. Рекомендуется Easy Effects (для PipeWire). "
            "Установите Easy Effects через менеджер пакетов вашего дистрибутива или как Flatpak "
            "(com.github.wwmm.easyeffects), затем откройте этот пункт снова. "
            "Также поддерживаются JamesDSP и PulseEffects."
        ),
    }
    cache_set("system_eq", info)
    return info


def open_system_eq_action() -> str:
    info = system_eq_info(force=True)
    if not info["available"]:
        return info.get("installHint") or "Системный эквалайзер не найден. Рекомендуется установить Easy Effects через менеджер пакетов или Flatpak (com.github.wwmm.easyeffects)."
    try:
        subprocess.Popen(
            info["cmd"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        return f"Открываю {info['name']}"
    except Exception:
        return f"Не удалось открыть {info['name']}"


def other_sock() -> str:
    return MPV_SOCKS[1] if ACTIVE_SOCK == MPV_SOCKS[0] else MPV_SOCKS[0]


def _parse_pactl_sinks(raw: str) -> dict[str, dict]:
    """Разбирает `pactl list sinks`: имена, активный порт и доступность портов."""
    sinks: dict[str, dict] = {}
    cur: dict | None = None
    in_ports = False
    for line in raw.splitlines():
        if line.startswith("Sink #"):
            cur = {"name": "", "state": "", "active_port": "", "ports": {}}
            in_ports = False
            continue
        if cur is None:
            continue
        if line.startswith("\tName: "):
            cur["name"] = line.split(": ", 1)[1].strip()
            sinks[cur["name"]] = cur
        elif line.startswith("\tState: "):
            cur["state"] = line.split(": ", 1)[1].strip()
        elif line.startswith("\tPorts:"):
            in_ports = True
        elif line.startswith("\tActive Port: "):
            cur["active_port"] = line.split(": ", 1)[1].strip()
            in_ports = False
        elif in_ports and line.startswith("\t\t"):
            text = line.strip()
            if ":" in text:
                pname = text.split(":", 1)[0].strip()
                if ", not available)" in text:
                    avail = "not available"
                elif ", available)" in text:
                    avail = "available"
                else:
                    avail = "unknown"
                cur["ports"][pname] = avail
        elif in_ports and line.startswith("\t") and not line.startswith("\t\t"):
            in_ports = False
    return sinks


def _audio_output_state(force: bool = False) -> tuple[dict | None, dict[str, dict]] | None:
    """Возвращает (текущее активное устройство вывода, все sink'и) или None, если pactl недоступен."""
    if not force:
        ok, cached = cache_get("audio_output", 3.0)
        if ok and isinstance(cached, list) and len(cached) == 2:
            return cached[0], cached[1]
    rc, raw = run_cmd(["pactl", "list", "sinks"], timeout=1.5)
    if rc != 0:
        return None
    sinks = _parse_pactl_sinks(raw)
    rc_d, default_raw = run_cmd(["pactl", "get-default-sink"], timeout=1.0)
    default_name = default_raw.strip() if rc_d == 0 else ""
    cur = sinks.get(default_name)
    if cur is None:
        for s in sinks.values():
            if s.get("state") == "RUNNING":
                cur = s
                break
        if cur is None and sinks:
            cur = next(iter(sinks.values()))
    if cur is None:
        return None, sinks
    port = str(cur.get("active_port", "") or "")
    result = ({
        "sink": str(cur.get("name", "") or ""),
        "port": port,
        "port_available": str((cur.get("ports") or {}).get(port, "unknown")),
    }, sinks)
    cache_set("audio_output", [result[0], result[1]])
    return result


def _audio_device_present(device: dict | None, sinks: dict[str, dict]) -> bool:
    if not device:
        return False
    sink_name = str(device.get("sink", "") or "")
    sink = sinks.get(sink_name)
    if not sink:
        return False
    port = str(device.get("port", "") or "")
    if port:
        avail = str((sink.get("ports") or {}).get(port, "unknown"))
        if avail == "not available":
            return False
    return True


def remember_audio_output(state: dict) -> None:
    """Запоминает текущее активное устройство вывода при старте/возобновлении воспроизведения."""
    state.pop("audioLost", None)
    info = _audio_output_state(force=True)
    if info is None:
        return
    current, _sinks = info
    if current and current.get("sink"):
        state["audioOutput"] = {"sink": current.get("sink", ""), "port": current.get("port", "")}
    else:
        state.pop("audioOutput", None)


def monitor_audio_output(state: dict) -> None:
    """Ставит воспроизведение на паузу при пропаже активного устройства и возобновляет при его возвращении."""
    info = _audio_output_state()
    if info is None:
        return
    current, sinks = info

    lost = state.get("audioLost") if isinstance(state.get("audioLost"), dict) else None
    if lost is not None:
        lost_sink = str(lost.get("sink", "") or "")
        lost_port = str(lost.get("port", "") or "")
        known = {str(x) for x in (lost.get("knownSinks") or [])}
        returned = False
        if lost_sink and lost_sink in sinks:
            if not lost_port:
                returned = True
            else:
                avail = str((sinks[lost_sink].get("ports") or {}).get(lost_port, "unknown"))
                returned = avail != "not available"
        new_default = bool(current and current.get("sink") and current.get("sink") not in known)
        if not returned and not new_default:
            return
        if returned and lost_sink and (not current or current.get("sink") != lost_sink):
            # Вернувшееся устройство ещё не стало устройством по умолчанию —
            # переключаем вывод на него, чтобы музыка продолжилась в наушниках.
            run_cmd(["pactl", "set-default-sink", lost_sink], timeout=1.0)
            refreshed = _audio_output_state(force=True)
            if refreshed is not None:
                current, sinks = refreshed
        state.pop("audioLost", None)
        if state.get("wantPlay") and not state.get("stopped"):
            mpv_ipc(["set_property", "pause", False])
            mpv_ipc(["set_property", "pause", False], sock=other_sock())
        if current and current.get("sink"):
            state["audioOutput"] = {"sink": current.get("sink", ""), "port": current.get("port", "")}
        elif returned and lost_sink:
            state["audioOutput"] = {"sink": lost_sink, "port": lost_port}
        else:
            state.pop("audioOutput", None)
        save_state(state)
        diag("audio_output_restored",
             sink=(current or {}).get("sink", lost_sink),
             port=(current or {}).get("port", lost_port))
        return

    active_session = bool(state.get("wantPlay") and not state.get("stopped") and state.get("currentTrack"))
    if not active_session:
        if current and current.get("sink"):
            rec = {"sink": current.get("sink", ""), "port": current.get("port", "")}
            if state.get("audioOutput") != rec:
                state["audioOutput"] = rec
                save_state(state)
        return

    prev = state.get("audioOutput") if isinstance(state.get("audioOutput"), dict) else None
    if prev and not _audio_device_present(prev, sinks):
        # Активное устройство исчезло (например, отключили наушники) — пауза до возвращения.
        mpv_ipc(["set_property", "pause", True])
        mpv_ipc(["set_property", "pause", True], sock=other_sock())
        state["audioLost"] = {
            "sink": str(prev.get("sink", "") or ""),
            "port": str(prev.get("port", "") or ""),
            "knownSinks": sorted(sinks.keys()),
            "ts": time.time(),
        }
        save_state(state)
        diag("audio_output_lost", sink=prev.get("sink", ""), port=prev.get("port", ""))
        return

    if current and current.get("sink"):
        rec = {"sink": current.get("sink", ""), "port": current.get("port", "")}
        if prev != rec:
            state["audioOutput"] = rec
            save_state(state)


def run_crossfade_worker(old_sock: str, new_sock: str, target_vol: int, fade_gen: str = "") -> None:
    def current() -> bool:
        return _fade_gen_current(fade_gen)

    # Wait up to 3.5s for new stream to start playing so there is zero silence gap
    for _ in range(44):
        if not current():
            return
        if mpv_prop("idle-active", True, sock=new_sock) is False:
            pos = mpv_prop("time-pos", 0.0, sock=new_sock)
            if pos is not None and float(pos) >= 0.0:
                break
        time.sleep(0.08)

    steps = 20
    for i in range(1, steps + 1):
        if not current():
            return
        t = i / steps
        smooth = t * t * (3.0 - 2.0 * t)
        v_new = int(round(target_vol * smooth))
        v_old = int(round(target_vol * (1.0 - smooth)))
        mpv_ipc(["set_property", "volume", v_new], sock=new_sock)
        mpv_ipc(["set_property", "volume", v_old], sock=old_sock)
        time.sleep(0.1)

    if not current():
        return
    mpv_ipc(["set_property", "volume", target_vol], sock=new_sock)
    mpv_ipc(["stop"], sock=old_sock)


def ym_request_raw(path: str, token: str, method: str = "GET", data: dict | None = None, json_body: dict | None = None) -> dict | str | None:
    url = f"{YM_API}{path}"
    headers = {
        "Authorization": f"OAuth {token}",
        "X-Yandex-Music-Client": "YandexMusicAndroid/24023621",
    }
    body = None
    if json_body is not None:
        body = json.dumps(json_body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    elif data is not None:
        body = urllib.parse.urlencode(data).encode("utf-8")
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    started = time.time()
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            raw = resp.read().decode("utf-8")
        try:
            result = json.loads(raw)
        except Exception:
            result = raw
        dur = time.time() - started
        if dur >= 0.5:
            diag("ym_request_slow", path=path, method=method, dur_ms=int(dur * 1000), ok=True)
        return result
    except Exception as exc:
        diag("ym_request_error", path=path, method=method, err=type(exc).__name__,
             dur_ms=int((time.time() - started) * 1000))
        return None


def ym_request(path: str, token: str, method: str = "GET", data: dict | None = None, json_body: dict | None = None) -> dict | None:
    """Обычный запрос: возвращает только JSON-объект (или None)."""
    result = ym_request_raw(path, token, method=method, data=data, json_body=json_body)
    return result if isinstance(result, dict) else None


def _api_error(res) -> bool:
    if res is None or not isinstance(res, dict):
        return True
    return res.get("error") is not None


def send_rotor_feedback(
    token: str,
    station: str,
    feedback_type: str,
    batch_id: str | None = None,
    track_id: str | None = None,
    from_: str | None = None,
    total_played_seconds: float | None = None,
) -> None:
    if not station:
        return
    path = f"/rotor/station/{urllib.parse.quote(station, safe=':')}/feedback"
    if batch_id:
        path += "?" + urllib.parse.urlencode({"batch-id": batch_id})
    payload = {
        "type": feedback_type,
        "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"),
    }
    if track_id:
        payload["trackId"] = str(track_id)
    if from_:
        payload["from"] = from_
    if total_played_seconds is not None:
        payload["totalPlayedSeconds"] = int(max(0, total_played_seconds))
    ym_request(path, token, method="POST", json_body=payload)


def radio_started_from(state: dict) -> str:
    uid = str(state.get("uid") or "")
    return f"mobile-radio-user-{uid}" if uid else "mobile-radio-user"


def send_transition_feedback(token: str, state: dict, queue: list, prev_idx: int | None, force_finished: bool = False) -> None:
    if prev_idx is None or not (0 <= prev_idx < len(queue)):
        return
    if str(state.get("station", "")).startswith("collection:"):
        return
    rotor_station = str(state.get("rotorStation") or "")
    if not rotor_station:
        return
    prev_track = queue[prev_idx]
    batch_id = str(prev_track.get("batchId") or "")
    if not batch_id:
        return
    played = float(mpv_prop("time-pos", 0.0) or 0.0)
    duration = float(mpv_prop("duration", 0.0) or (prev_track.get("durationMs", 0) / 1000.0))
    finished = bool(force_finished) or (duration > 5.0 and played >= duration - 5.0)
    played_for_feedback = duration if (finished and played <= 0.01) else played
    send_rotor_feedback(
        token,
        rotor_station,
        "trackFinished" if finished else "skip",
        batch_id=batch_id,
        track_id=prev_track.get("id"),
        total_played_seconds=played_for_feedback,
    )


def get_uid(token: str, state: dict) -> str | None:
    token_hash = hashlib.sha1(token.encode()).hexdigest()[:12]
    if state.get("uid") and state.get("uidToken") == token_hash:
        return str(state["uid"])
    if state.get("uidFailToken") == token_hash and time.time() - float(state.get("uidFailTs", 0) or 0) < 20.0:
        return None
    acc = ym_request("/account/status", token)
    uid = str(acc.get("result", {}).get("account", {}).get("uid", "")) if isinstance(acc, dict) else ""
    if uid:
        state["uid"] = uid
        state["uidToken"] = token_hash
        state.pop("uidFailTs", None)
        state.pop("uidFailToken", None)
        save_state(state)
    else:
        state["uidFailTs"] = time.time()
        state["uidFailToken"] = token_hash
        save_state(state)
    return uid or None


def _normalize_playlist_item(pl: dict) -> dict | None:
    kind = pl.get("kind")
    title = pl.get("title")
    if kind is None or not title:
        return None
    owner = pl.get("owner") or {}
    uid = owner.get("uid")
    return {
        "id": str(kind),
        "title": str(title),
        "count": int(pl.get("trackCount", 0) or 0),
        "ownerUid": str(uid) if uid is not None else "",
        "revision": int(pl.get("revision", 0) or 0),
    }


def _playlist_revision(token: str, uid: str, kind: str) -> int:
    res = ym_request(f"/users/{uid}/playlists/{urllib.parse.quote(str(kind))}", token)
    if isinstance(res, dict):
        result = res.get("result") or {}
        if isinstance(result, dict):
            return int(result.get("revision", 0) or 0)
    return 0


def get_liked_ids(token: str, uid: str, state: dict, force: bool = False) -> set[str]:
    now = time.time()
    if not force and now - state.get("likesTs", 0) < 60 and isinstance(state.get("likedIds"), list):
        return set(state["likedIds"])
    token_hash = hashlib.sha1(token.encode()).hexdigest()[:12]
    if not force and state.get("likesFailToken") == token_hash and now - float(state.get("likesFailTs", 0) or 0) < 20.0:
        return set(state.get("likedIds") or [])
    res = ym_request(f"/users/{uid}/likes/tracks", token)
    if not _api_error(res):
        liked = []
        for item in res.get("result", {}).get("library", {}).get("tracks", []):
            tid = str(item.get("id", ""))
            if tid:
                liked.append(tid)
        state["likedIds"] = liked
        state["likesTs"] = now
        state.pop("likesFailTs", None)
        state.pop("likesFailToken", None)
        save_state(state)
        return set(liked)
    state["likesFailTs"] = now
    state["likesFailToken"] = token_hash
    save_state(state)
    return set(state.get("likedIds") or [])


def get_disliked_ids(token: str, uid: str, state: dict, force: bool = False) -> set[str]:
    now = time.time()
    if not force and now - state.get("dislikesTs", 0) < 60 and isinstance(state.get("dislikedIds"), list):
        return set(state["dislikedIds"])
    token_hash = hashlib.sha1(token.encode()).hexdigest()[:12]
    if not force and state.get("dislikesFailToken") == token_hash and now - float(state.get("dislikesFailTs", 0) or 0) < 20.0:
        return set(state.get("dislikedIds") or [])
    res = ym_request(f"/users/{uid}/dislikes/tracks", token)
    if not _api_error(res):
        disliked = []
        for item in res.get("result", {}).get("library", {}).get("tracks", []):
            tid = str(item.get("id", ""))
            if tid:
                disliked.append(tid)
        state["dislikedIds"] = disliked
        state["dislikesTs"] = now
        state.pop("dislikesFailTs", None)
        state.pop("dislikesFailToken", None)
        save_state(state)
        return set(disliked)
    state["dislikesFailTs"] = now
    state["dislikesFailToken"] = token_hash
    save_state(state)
    return set(state.get("dislikedIds") or [])


def get_track_mp3_url(token: str, track_id: str) -> str | None:
    dl_info = ym_request(f"/tracks/{track_id}/download-info", token)
    if not dl_info:
        return None
    variants = [v for v in dl_info.get("result", []) if v.get("codec") == "mp3"]
    if not variants:
        variants = dl_info.get("result", [])
    if not variants:
        return None
    best = max(variants, key=lambda v: v.get("bitrateInKbps", 0))
    info_url = best.get("downloadInfoUrl")
    if not info_url:
        return None
    try:
        with urllib.request.urlopen(info_url, timeout=8) as r:
            xml_data = r.read().decode("utf-8")
        root = ET.fromstring(xml_data)
        host = root.findtext("host", "")
        path = root.findtext("path", "")
        ts = root.findtext("ts", "")
        s = root.findtext("s", "")
        sign_src = "XGRlBW9FXlekgbPrRHuSiA" + path[1:] + s
        sign = hashlib.md5(sign_src.encode("utf-8")).hexdigest()
        return f"https://{host}/get-mp3/{sign}/{ts}{path}"
    except Exception:
        return None


def fetch_user_collections(token: str, uid: str, state: dict, force: bool = False) -> list[dict]:
    now = time.time()
    if not force and now - state.get("collectionsTs", 0) < 120 and isinstance(state.get("collections"), list):
        return state["collections"]
    res = ym_request(f"/users/{uid}/playlists/list", token)
    if _api_error(res) and isinstance(state.get("collections"), list) and state["collections"]:
        # Не затираем кэш плейлистов при сетевой/API-ошибке — повторим позже.
        state["collectionsTs"] = now
        save_state(state)
        return state["collections"]
    cols = [{"id": "likes", "title": "Мне нравится", "count": len(state.get("likedIds", [])), "ownerUid": uid, "revision": 0}]
    if isinstance(res, dict):
        for pl in res.get("result", []) or []:
            item = _normalize_playlist_item(pl if isinstance(pl, dict) else {})
            if item:
                cols.append(item)
    state["collections"] = cols[:50]
    state["collectionsTs"] = now
    save_state(state)
    return state["collections"]


def _track_from_api(t: dict) -> dict | None:
    tid = str(t.get("id", ""))
    if not tid:
        return None
    artists = ", ".join(a.get("name", "") for a in t.get("artists", []) if a.get("name"))
    albums = t.get("albums") or []
    album = albums[0].get("title", "") if albums else ""
    album_id = str(albums[0].get("id", "")) if albums and albums[0].get("id") is not None else ""
    cover = t.get("coverUri", "")
    art_url = f"https://{cover.replace('%%', '400x400')}" if cover else ""
    return {
        "id": tid,
        "title": t.get("title", "Без названия"),
        "artist": artists or "Яндекс Музыка",
        "album": album,
        "albumId": album_id,
        "artUrl": art_url,
        "durationMs": int(t.get("durationMs", 0) or 0),
    }


def fetch_collection_tracks(token: str, uid: str, col_id: str) -> list[dict]:
    raw_tracks = []
    if col_id == "likes":
        res = ym_request(f"/users/{uid}/likes/tracks", token)
        tids = [str(item.get("id", "")) for item in (res or {}).get("result", {}).get("library", {}).get("tracks", []) if item.get("id")][:100]
        if tids:
            tr_res = ym_request("/tracks", token, method="POST", data={"track-ids": ",".join(tids)})
            raw_tracks = (tr_res or {}).get("result", [])
    else:
        res = ym_request(f"/users/{uid}/playlists/{urllib.parse.quote(str(col_id))}", token)
        for item in (res or {}).get("result", {}).get("tracks", [])[:100]:
            if isinstance(item, dict) and item.get("track"):
                raw_tracks.append(item["track"])

    tracks = []
    for t in raw_tracks:
        track = _track_from_api(t if isinstance(t, dict) else {})
        if track:
            tracks.append(track)
    return tracks


def _ensure_track_album_id(token: str, track: dict) -> dict:
    if track.get("albumId"):
        return track
    tid = str(track.get("id") or "")
    if not tid:
        return track
    res = ym_request("/tracks", token, method="POST", data={"track-ids": tid})
    items = (res or {}).get("result") if isinstance(res, dict) else None
    if isinstance(items, list):
        for t in items:
            full = _track_from_api(t if isinstance(t, dict) else {})
            if full and str(full.get("id")) == tid and full.get("albumId"):
                track = {**track, **full}
                return track
    return track


def _playlist_change_diff_insert(track_id: str, album_id: str, at: int = 0) -> str:
    op = {"op": "insert", "at": int(at), "tracks": [{"id": str(track_id), "albumId": int(album_id) if str(album_id).isdigit() else str(album_id)}]}
    return json.dumps([op], ensure_ascii=False)


def _playlist_change_diff_delete(from_idx: int, to_idx: int) -> str:
    op = {"op": "delete", "from": int(from_idx), "to": int(to_idx)}
    return json.dumps([op], ensure_ascii=False)


def fetch_station_tracks(
    token: str,
    station: str,
    last_track_id: str | None = None,
    apply_settings: bool = False,
) -> tuple[list[dict], str, str]:
    target_station = station
    if station in MOOD_ENERGY_MAP:
        target_station = "user:onyourwave"
        if apply_settings:
            ym_request(
                "/rotor/station/user:onyourwave/settings2",
                token,
                method="POST",
                json_body={"moodEnergy": MOOD_ENERGY_MAP[station], "diversity": "default"},
            )

    def request_tracks(station_id: str) -> dict | None:
        path = f"/rotor/station/{urllib.parse.quote(station_id, safe=':')}/tracks?settings2=true"
        if last_track_id:
            path += f"&queue={urllib.parse.quote(str(last_track_id))}"
        return ym_request(path, token)

    res = request_tracks(target_station)
    if (not res or not res.get("result", {}).get("sequence")) and target_station != "user:onyourwave":
        target_station = "user:onyourwave"
        res = request_tracks(target_station)
    if not res:
        return [], "", target_station

    result = res.get("result", {}) or {}
    seq = result.get("sequence", []) or []
    batch_id = str(result.get("batchId", "") or "")
    tracks = []
    seen_ids = set()
    for item in seq:
        t = item.get("track") or {}
        tid = str(t.get("id", ""))
        if not tid or tid in seen_ids:
            continue
        seen_ids.add(tid)
        track = _track_from_api(t if isinstance(t, dict) else {})
        if track:
            track["batchId"] = batch_id
            tracks.append(track)
    return tracks, batch_id, target_station


def _collect_fresh_tracks(tracks: list[dict], existing: set[str]) -> list[dict]:
    fresh = []
    for t in tracks or []:
        tid = str(t.get("id", ""))
        if tid and tid not in existing:
            existing.add(tid)
            fresh.append(t)
    return fresh


def play_track_at(token: str, state: dict, idx: int, record_history: bool = True, finished_hint: bool = False) -> str:
    queue = state.get("queue", [])
    if not queue:
        return "Очередь пуста"
    prev_idx = state.get("index")
    if idx < 0:
        idx = 0
    if idx >= len(queue):
        if str(state.get("station", "")).startswith("collection:"):
            idx = 0
        else:
            station = state.get("station", "user:onyourwave")
            last_id = queue[-1].get("id") if queue else None
            more, _batch_id, used_station = fetch_station_tracks(token, station, last_id)
            existing = {str(t.get("id")) for t in queue}
            fresh = _collect_fresh_tracks(more, existing)
            if not fresh:
                # Повтор с id из уже имеющихся треков не может дать новых —
                # запрашиваем свежую партию без привязки к очереди.
                more, _batch_id, used_station = fetch_station_tracks(token, used_station or station)
                fresh = _collect_fresh_tracks(more, existing)
            disliked = {str(x) for x in state.get("dislikedIds", [])}
            fresh = [t for t in fresh if str(t.get("id")) not in disliked]
            if not fresh:
                state["wantPlay"] = False
                state["stopped"] = True
                save_state(state)
                return "Волна закончилась — выберите другую волну"
            if used_station:
                state["rotorStation"] = used_station
            new_idx = len(queue)
            queue.extend(fresh)
            if len(queue) > 200:
                drop = len(queue) - 200
                queue = queue[drop:]
                new_idx -= drop
                # Сдвигаем все сохранённые индексы, иначе история и feedback
                # указывают на другие треки после обрезки начала очереди.
                hist = [h - drop for h in (state.get("history") or []) if isinstance(h, int)]
                state["history"] = [h for h in hist if h >= 0]
                cur = state.get("index")
                if isinstance(cur, int):
                    state["index"] = max(0, cur - drop)
                if prev_idx is not None:
                    prev_idx -= drop
                    if prev_idx < 0:
                        prev_idx = None
            state["queue"] = queue
            idx = max(0, new_idx)

    track = state["queue"][idx]
    stream_url = get_track_mp3_url(token, track["id"])
    if not stream_url:
        return "Не удалось получить поток трека"

    preset = eq_preset_id(state)
    if not ensure_mpv(state.get("volume", 0.7), eq_preset=preset):
        return "Не удалось запустить mpv"

    is_collection = str(state.get("station", "")).startswith("collection:")
    rotor_station = str(state.get("rotorStation") or "")
    if prev_idx is not None and prev_idx != idx:
        send_transition_feedback(token, state, state["queue"], prev_idx, force_finished=finished_hint)

    if record_history and prev_idx is not None and prev_idx != idx and 0 <= prev_idx < len(state["queue"]):
        hist = state.get("history", [])
        hist.append(prev_idx)
        state["history"] = hist[-30:]

    global ACTIVE_SOCK
    target_vol = float(state.get("volume", 0.7))
    target_pct = int(round(target_vol * 100))
    old_playing = (mpv_prop("idle-active", True) is False) and (mpv_prop("pause", True) is False)
    fade_gen = str(time.time_ns())
    _write_fade_gen(fade_gen)

    if old_playing:
        old_sock = ACTIVE_SOCK
        new_slot = 1 - int(state.get("activeSlot", 0) or 0)
        new_sock = MPV_SOCKS[new_slot]
        if not ensure_mpv(0.0, sock=new_sock, eq_preset=preset):
            return "Не удалось запустить mpv"
        apply_eq_to_sock(preset, sock=new_sock)
        mpv_ipc(["set_property", "volume", 0], sock=new_sock)
        mpv_ipc(["loadfile", stream_url, "replace"], sock=new_sock)
        mpv_ipc(["set_property", "pause", False], sock=new_sock)
        ACTIVE_SOCK = new_sock
        state["activeSlot"] = new_slot
        state["crossfadeGuardTs"] = time.time()
        try:
            subprocess.Popen(
                [
                    sys.executable,
                    os.path.abspath(__file__),
                    "--fade-old", old_sock,
                    "--fade-new", new_sock,
                    "--fade-vol", str(target_pct),
                    "--fade-gen", fade_gen,
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
        except Exception:
            mpv_ipc(["set_property", "volume", target_pct], sock=new_sock)
            mpv_ipc(["stop"], sock=old_sock)
    else:
        if not ensure_mpv(target_vol, eq_preset=preset):
            return "Не удалось запустить mpv"
        apply_eq_to_sock(preset, sock=ACTIVE_SOCK)
        mpv_ipc(["set_property", "volume", target_pct])
        mpv_ipc(["loadfile", stream_url, "replace"])
        mpv_ipc(["set_property", "pause", False])

    state["index"] = idx
    state["wantPlay"] = True
    state["stopped"] = False
    state.pop("advanceFailTs", None)
    state["currentTrack"] = track
    remember_audio_output(state)

    if not is_collection and rotor_station and track.get("batchId"):
        send_rotor_feedback(
            token,
            rotor_station,
            "trackStarted",
            batch_id=str(track.get("batchId")),
            track_id=track.get("id"),
        )

    recent = state.get("recentArtists", [])
    main_artist = track.get("artist", "").split(",")[0].strip()
    if main_artist and main_artist != "Яндекс Музыка":
        recent = [a for a in recent if a.get("name") != main_artist]
        recent.insert(0, {"name": main_artist, "artUrl": track.get("artUrl", "")})
        state["recentArtists"] = recent[:10]

    save_state(state)
    return ""


def _mpris_metadata(svc: str) -> dict | None:
    qdbus = qdbus_bin()
    if not qdbus:
        return None
    rc, meta_raw = run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Metadata"])
    if rc != 0 or not meta_raw:
        return None
    meta = {}
    for line in meta_raw.splitlines():
        if ": " in line:
            k, v = line.split(": ", 1)
            meta[k.strip()] = v.strip()
    return meta


def find_mpris_service(force: bool = False) -> tuple[str | None, dict]:
    if not force:
        ok, cached_svc = cache_get("mpris_svc", 10.0)
        if ok and isinstance(cached_svc, str) and cached_svc:
            meta = _mpris_metadata(cached_svc)
            if meta is not None:
                return cached_svc, meta
            cache_clear("mpris_svc")
    qdbus = qdbus_bin()
    if not qdbus:
        return None, {}
    rc, services_raw = run_cmd([qdbus])
    if rc != 0:
        return None, {}
    candidates = [
        line.strip() for line in services_raw.splitlines()
        if line.strip().startswith("org.mpris.MediaPlayer2.")
    ]
    candidates.sort(key=lambda s: (
        0 if "yandex" in s.lower() else (1 if "plasma-browser-integration" in s else 2)
    ))
    for svc in candidates:
        meta = _mpris_metadata(svc)
        if meta is None:
            continue
        url = meta.get("xesam:url", "")
        _, identity = run_cmd([qdbus, svc, MPRIS_PATH, "org.mpris.MediaPlayer2.Identity"])
        if "music.yandex." in url or "yandex" in identity.lower() or "yandex" in svc.lower():
            cache_set("mpris_svc", svc)
            return svc, meta
    return None, {}


def advance_track(token: str, state: dict, finished_hint: bool = False) -> str:
    queue = state.get("queue", [])
    if not queue:
        return "Очередь пуста"
    mode = state.get("playMode", "sequential")
    cur_idx = state.get("index", 0)
    station = str(state.get("station", "user:onyourwave"))
    is_collection = station.startswith("collection:")

    def stop_collection_end(msg: str = "") -> str:
        mpv_ipc(["stop"])
        state["wantPlay"] = False
        state["stopped"] = True
        state.pop("advanceFailTs", None)
        save_state(state)
        return msg

    def fail(msg: str) -> str:
        state["advanceFailTs"] = time.time()
        save_state(state)
        return msg

    def try_play(idx: int) -> str:
        state.pop("advanceFailTs", None)
        err = play_track_at(token, state, idx, finished_hint=finished_hint)
        if not err:
            state.pop("advanceFailTs", None)
            return ""
        track = (state.get("queue") or [{}])[idx] if 0 <= idx < len(state.get("queue") or []) else {}
        diag("advance_play_failed", index=idx, track_id=str(track.get("id", "")), err=(err or "")[:160])
        if err == "Не удалось получить поток трека":
            return err
        return fail(err)

    def try_candidates(indices: list[int]) -> str:
        last_err = ""
        for idx in indices:
            err = try_play(idx)
            if not err:
                return ""
            last_err = err
            if err != "Не удалось получить поток трека":
                return err
            # skip unplayable track and continue
        if last_err == "Не удалось получить поток трека":
            return fail("Не удалось получить поток ни одного из следующих треков")
        return fail(last_err or "Не удалось продолжить воспроизведение")

    if mode == "shuffle" and len(queue) > 1:
        disliked = {str(x) for x in state.get("dislikedIds", [])}
        candidates = [i for i in range(len(queue))
                      if i != cur_idx and str(queue[i].get("id")) not in disliked]
        if not candidates:
            candidates = [i for i in range(len(queue)) if i != cur_idx]
        random.shuffle(candidates)
        return try_candidates(candidates[: min(10, len(candidates))])

    if mode == "loop":
        n = len(queue)
        candidates = [((cur_idx + 1 + offset) % n) for offset in range(n)]
        return try_candidates(candidates[: min(10, len(candidates))])

    # sequential
    attempts = 0
    idx = cur_idx + 1
    last_err = ""
    max_attempts = 10
    while attempts < max_attempts:
        if idx >= len(state.get("queue") or []):
            if is_collection:
                return stop_collection_end("")
            # play_track_at() can extend queue for non-collection stations
        err = try_play(idx)
        if not err:
            return ""
        last_err = err
        if err != "Не удалось получить поток трека":
            return err
        attempts += 1
        idx += 1
        if is_collection and idx >= len(state.get("queue") or []):
            return stop_collection_end("Не удалось воспроизвести оставшиеся треки коллекции")
        if not is_collection and idx >= len(state.get("queue") or []) + 5:
            break

    if last_err == "Не удалось получить поток трека":
        if is_collection:
            return stop_collection_end("Не удалось воспроизвести оставшиеся треки коллекции")
        return fail("Не удалось получить поток ни одного из следующих треков")
    return fail(last_err or "Не удалось продолжить воспроизведение")


def _base_status(state: dict, sys_eq: dict, *, mode: str, active: bool, has_token: bool, status: str,
                 title: str = "", artist: str = "", album: str = "", art_url: str = "",
                 length_us: int = 0, position_us: int = 0, volume: float = 0.7,
                 liked: bool = False, disliked: bool = False, eq_available: bool = False,
                 message: str = "") -> dict:
    return {
        "mode": mode,
        "active": active,
        "hasToken": has_token,
        "status": status,
        "station": state.get("station", "user:onyourwave") if has_token else "",
        "title": title,
        "artist": artist,
        "album": album,
        "artUrl": art_url,
        "lengthUs": length_us,
        "positionUs": position_us,
        "volume": max(0.0, min(1.0, volume)),
        "liked": liked,
        "disliked": disliked,
        "playMode": state.get("playMode", "sequential"),
        "eqPreset": eq_preset_id(state),
        "eqPresets": [{"id": pid, "label": EQ_PRESETS[pid]["label"]} for pid in EQ_PRESET_ORDER],
        "eqAvailable": eq_available,
        "systemEqAvailable": bool(sys_eq["available"]),
        "systemEqName": sys_eq.get("name", "Easy Effects"),
        "systemEqHint": sys_eq.get("installHint", ""),
        "message": message,
    }


def auto_advance_tick(token: str, state: dict) -> str:
    """Мониторит аудиоустройство и выполняет автопереход. Возвращает текст ошибки или ''."""
    monitor_audio_output(state)
    if not (state.get("wantPlay") and not state.get("stopped")):
        return ""
    track = state.get("currentTrack") or {}
    idle = mpv_prop("idle-active", True)
    eof = mpv_prop("eof-reached", False)
    seeking = mpv_prop("seeking", False)
    pos_sec = mpv_prop("time-pos", 0.0) or 0.0
    dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
    now = time.time()
    in_seek_guard = (now - float(state.get("seekGuardTs", 0) or 0)) < 3.0
    in_fade_guard = (now - float(state.get("crossfadeGuardTs", 0) or 0)) < 5.0
    in_advance_cooldown = (now - float(state.get("advanceFailTs", 0) or 0)) < ADVANCE_RETRY_COOLDOWN
    near_end = (dur_sec > 10.0) and (pos_sec > 0.0) and ((float(dur_sec) - float(pos_sec)) <= 3.2)
    if seeking or in_seek_guard or in_fade_guard or in_advance_cooldown or state.get("audioLost"):
        return ""
    if not (idle is True or eof is True or near_end) or not state.get("queue"):
        return ""
    old_idx = state.get("index")
    err = advance_track(token, state, finished_hint=bool(eof or near_end))
    diag("auto_advance", old_index=old_idx, new_index=state.get("index"),
         idle=idle, eof=eof, near_end=near_end, err=(err or "")[:120])
    # Защита: если mpv не запускает воспроизведение несколько раз подряд,
    # не перебираем всю очередь за секунды, а останавливаемся с понятным сообщением.
    if mpv_prop("idle-active", True) is True:
        streak = int(state.get("idleAdvanceStreak", 0) or 0) + 1
        state["idleAdvanceStreak"] = streak
        if streak >= 3 and not err:
            err = "Не удалось запустить воспроизведение (проверьте аудиоустройство и эквалайзер)"
            state["wantPlay"] = False
            state["stopped"] = True
            state.pop("idleAdvanceStreak", None)
            diag("idle_advance_stop", streak=streak, index=state.get("index"))
        save_state(state)
    else:
        state.pop("idleAdvanceStreak", None)
    return err or ""


def build_standalone_status(token: str, state: dict, extra_msg: str = "", extra_data: dict | None = None, allow_auto_advance: bool = True) -> dict:
    global ACTIVE_SOCK
    if allow_auto_advance:
        lock = acquire_state_lock()
        if lock is not None:
            try:
                fresh = load_state()
                state.clear()
                state.update(fresh)
                ACTIVE_SOCK = MPV_SOCKS[int(state.get("activeSlot", 0) or 0) % 2]
                tick_msg = auto_advance_tick(token, state)
                if tick_msg and not extra_msg:
                    extra_msg = tick_msg
            finally:
                release_state_lock(lock)

    track = state.get("currentTrack") or {}
    idle = mpv_prop("idle-active", True)
    paused = mpv_prop("pause", True)
    pos_sec = mpv_prop("time-pos", 0.0) or 0.0
    dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
    vol_pct = mpv_prop("volume", None)
    vol = (float(vol_pct) / 100.0) if vol_pct is not None else float(state.get("volume", 0.7))

    if state.get("stopped") or not track:
        status = "Stopped"
    elif idle is False and paused is False:
        status = "Playing"
    elif idle is False and paused is True:
        status = "Paused"
    else:
        status = "Stopped"

    uid = get_uid(token, state)
    liked = False
    disliked = False
    collections = []
    if uid:
        if track.get("id"):
            liked = track["id"] in get_liked_ids(token, uid, state)
            disliked = track["id"] in get_disliked_ids(token, uid, state)
        collections = fetch_user_collections(token, uid, state)

    recent = state.get("recentArtists", [])
    known = {a.get("name") for a in recent}
    for qt in state.get("queue", [])[:12]:
        aname = qt.get("artist", "").split(",")[0].strip()
        if aname and aname != "Яндекс Музыка" and aname not in known:
            known.add(aname)
            recent.append({"name": aname, "artUrl": qt.get("artUrl", "")})
    recent = recent[:10]

    sys_eq = system_eq_info()
    res_dict = _base_status(
        state, sys_eq,
        mode="standalone", active=True, has_token=True, status=status,
        title=track.get("title", ""), artist=track.get("artist", ""),
        album=track.get("album", ""), art_url=track.get("artUrl", ""),
        length_us=int(float(dur_sec) * 1_000_000), position_us=int(float(pos_sec) * 1_000_000),
        volume=vol, liked=liked, disliked=disliked, eq_available=True, message=extra_msg,
    )
    res_dict["collections"] = collections
    res_dict["recentArtists"] = recent
    if extra_data:
        res_dict.update(extra_data)
    return res_dict


def handle_standalone_action(action: str, value: str | None, token: str, download_dir: str, state: dict, extra_out: dict | None = None) -> str:
    station = state.get("station", "user:onyourwave")

    def refresh_collections(force: bool = True):
        uid = get_uid(token, state)
        if not uid:
            return []
        cols = fetch_user_collections(token, uid, state, force=force)
        if extra_out is not None:
            extra_out["collections"] = cols
        return cols

    def open_collection(col_id: str, msg: str = ""):
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        tracks = fetch_collection_tracks(token, uid, col_id)
        state["previewColId"] = str(col_id)
        state["previewTracks"] = tracks
        save_state(state)
        if extra_out is not None:
            extra_out["collectionTracks"] = tracks
            extra_out["collectionId"] = str(col_id)
            extra_out["collectionTitle"] = next((c.get("title", "") for c in (state.get("collections") or []) if str(c.get("id")) == str(col_id)), "")
        return msg

    if action == "collection_list" and value:
        return open_collection(str(value))

    if action == "collection_play_at" and value is not None:
        try:
            idx = int(value)
        except ValueError:
            idx = 0
        tracks = state.get("previewTracks") or []
        col_id = state.get("previewColId", "likes")
        if not tracks:
            return "Список пуст"
        state["station"] = f"collection:{col_id}"
        state["rotorStation"] = ""
        state["queue"] = tracks
        state["index"] = max(0, min(len(tracks) - 1, idx))
        state["history"] = []
        save_state(state)
        return play_track_at(token, state, state["index"])

    if action == "playlist_create":
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        title = (value or "").strip()
        if not title:
            return "Введите название плейлиста"
        res = ym_request(f"/users/{uid}/playlists/create", token, method="POST", data={"title": title, "visibility": "private"})
        if _api_error(res):
            return "Не удалось создать плейлист"
        refresh_collections(force=True)
        return f"Плейлист создан: {title}"

    if action == "playlist_rename" and value:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        raw = str(value)
        kind, _, new_title = raw.partition("::")
        kind = kind.strip()
        new_title = new_title.strip()
        if not kind or kind == "likes":
            return "Этот плейлист нельзя переименовать"
        if not new_title:
            return "Введите новое название"
        res = ym_request(f"/users/{uid}/playlists/{urllib.parse.quote(kind)}/name", token, method="POST", data={"value": new_title})
        if _api_error(res):
            return "Не удалось переименовать плейлист"
        refresh_collections(force=True)
        if str(state.get("previewColId")) == kind:
            open_collection(kind)
        return f"Плейлист переименован: {new_title}"

    if action == "playlist_delete" and value:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        kind = str(value).strip()
        if not kind or kind == "likes":
            return "Этот плейлист нельзя удалить"
        res = ym_request_raw(f"/users/{uid}/playlists/{urllib.parse.quote(kind)}/delete", token, method="POST")
        ok = isinstance(res, str) and res.strip().lower() == "ok"
        ok = ok or (isinstance(res, dict) and str(res.get("result", "")).lower() == "ok")
        if not ok:
            return "Не удалось удалить плейлист"
        refresh_collections(force=True)
        if str(state.get("previewColId")) == kind:
            state["previewTracks"] = []
            state["previewColId"] = "likes"
            save_state(state)
            if extra_out is not None:
                extra_out["collectionTracks"] = []
                extra_out["collectionId"] = "likes"
                extra_out["closeCollection"] = True
        return "Плейлист удалён"

    if action == "playlist_add_track" and value:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        kind = str(value).strip()
        if not kind or kind == "likes":
            return "Добавлять можно только в пользовательский плейлист"
        track = state.get("currentTrack") or {}
        track = _ensure_track_album_id(token, dict(track))
        track_id = str(track.get("id") or "")
        album_id = str(track.get("albumId") or "")
        if not track_id or not album_id:
            return "У текущего трека нет данных для добавления"
        revision = _playlist_revision(token, uid, kind)
        diff = _playlist_change_diff_insert(track_id, album_id, at=0)
        res = ym_request(
            f"/users/{uid}/playlists/{urllib.parse.quote(kind)}/change",
            token,
            method="POST",
            data={"kind": kind, "revision": revision, "diff": diff},
        )
        if _api_error(res):
            return "Не удалось добавить трек в плейлист"
        refresh_collections(force=True)
        if str(state.get("previewColId")) == kind:
            open_collection(kind)
        return "Трек добавлен в плейлист"

    if action == "playlist_remove_track" and value is not None:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        kind = str(state.get("previewColId") or "").strip()
        if not kind or kind == "likes":
            return "Удалять треки можно только из пользовательского плейлиста"
        try:
            idx = int(value)
        except ValueError:
            return "Некорректный индекс трека"
        tracks = state.get("previewTracks") or []
        if idx < 0 or idx >= len(tracks):
            return "Трек не найден"
        revision = _playlist_revision(token, uid, kind)
        diff = _playlist_change_diff_delete(idx, idx + 1)
        res = ym_request(
            f"/users/{uid}/playlists/{urllib.parse.quote(kind)}/change",
            token,
            method="POST",
            data={"kind": kind, "revision": revision, "diff": diff},
        )
        if _api_error(res):
            return "Не удалось удалить трек из плейлиста"
        refresh_collections(force=True)
        open_collection(kind)
        return "Трек удалён из плейлиста"

    if action == "station" and value:
        if value == state.get("station") and state.get("queue"):
            if state.get("stopped") or mpv_prop("idle-active", True) is True:
                return play_track_at(token, state, state.get("index", 0))
            return ""
        tracks, batch_id, used_station = fetch_station_tracks(token, value, apply_settings=True)
        if not tracks:
            return "Не удалось загрузить волну (проверь токен)"
        state["station"] = value
        state["rotorStation"] = used_station
        state["queue"] = tracks
        state["index"] = 0
        state["history"] = []
        save_state(state)
        send_rotor_feedback(
            token,
            used_station,
            "radioStarted",
            batch_id=batch_id,
            from_=radio_started_from(state),
        )
        return play_track_at(token, state, 0)

    if action == "collection" and value:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        tracks = fetch_collection_tracks(token, uid, value)
        if not tracks:
            return "Коллекция пуста или недоступна"
        state["station"] = f"collection:{value}"
        state["rotorStation"] = ""
        state["queue"] = tracks
        state["index"] = 0
        state["history"] = []
        save_state(state)
        return play_track_at(token, state, 0)

    if action == "in_style":
        cur = state.get("currentTrack") or {}
        artist_q = (value or cur.get("artist", "")).split(",")[0].strip()
        if not artist_q:
            return "Нет активного артиста"
        res = ym_request(f"/search?text={urllib.parse.quote(artist_q)}&type=artist&page=0", token)
        artists = (res or {}).get("result", {}).get("artists", {}).get("results", [])
        if not artists:
            return "Артист не найден"
        aid = str(artists[0].get("id", ""))
        if not aid:
            return "Артист не найден"
        st_id = f"artist:{aid}"
        tracks, batch_id, used_station = fetch_station_tracks(token, st_id, apply_settings=True)
        if not tracks:
            return "Волна по артисту недоступна"
        state["station"] = st_id
        state["rotorStation"] = used_station
        state["queue"] = tracks
        state["index"] = 0
        state["history"] = []
        save_state(state)
        send_rotor_feedback(
            token,
            used_station,
            "radioStarted",
            batch_id=batch_id,
            from_=radio_started_from(state),
        )
        return play_track_at(token, state, 0)

    if action == "play":
        if state.get("stopped") or mpv_prop("idle-active", True) is True or not state.get("queue"):
            if not state.get("queue"):
                tracks, batch_id, used_station = fetch_station_tracks(token, station, apply_settings=True)
                if not tracks:
                    return "Не удалось загрузить треки (проверь токен)"
                state["rotorStation"] = used_station
                state["queue"] = tracks
                state["index"] = 0
                send_rotor_feedback(
                    token,
                    used_station,
                    "radioStarted",
                    batch_id=batch_id,
                    from_=radio_started_from(state),
                )
            if state.get("stopped") and state.get("index", 0) >= len(state.get("queue") or []):
                state["index"] = 0
            state.pop("idleAdvanceStreak", None)
            return play_track_at(token, state, state.get("index", 0))
        mpv_ipc(["set_property", "pause", False])
        state["wantPlay"] = True
        state["stopped"] = False
        remember_audio_output(state)
        save_state(state)
        return ""

    if action == "pause":
        mpv_ipc(["set_property", "pause", True])
        mpv_ipc(["stop"], sock=other_sock())
        _write_fade_gen(str(time.time_ns()))
        mpv_ipc(["set_property", "volume", int(round(float(state.get("volume", 0.7)) * 100))])
        state["wantPlay"] = False
        save_state(state)
        return ""

    if action == "playpause":
        if mpv_prop("idle-active", True) is True:
            return handle_standalone_action("play", None, token, download_dir, state)
        paused = mpv_prop("pause", True)
        mpv_ipc(["set_property", "pause", not paused])
        mpv_ipc(["stop"], sock=other_sock())
        state["wantPlay"] = bool(paused)
        if paused:
            remember_audio_output(state)
        else:
            _write_fade_gen(str(time.time_ns()))
            mpv_ipc(["set_property", "volume", int(round(float(state.get("volume", 0.7)) * 100))])
            state.pop("audioLost", None)
        save_state(state)
        return ""

    if action == "stop":
        mpv_ipc(["stop"])
        mpv_ipc(["stop"], sock=other_sock())
        _write_fade_gen(str(time.time_ns()))
        state["wantPlay"] = False
        state["stopped"] = True
        state.pop("audioLost", None)
        state.pop("audioOutput", None)
        save_state(state)
        return ""

    if action == "next":
        if not state.get("queue"):
            tracks, batch_id, used_station = fetch_station_tracks(token, station, apply_settings=True)
            if not tracks:
                return "Не удалось загрузить треки (проверь токен)"
            state["rotorStation"] = used_station
            state["queue"] = tracks
            state["index"] = 0
            send_rotor_feedback(
                token,
                used_station,
                "radioStarted",
                batch_id=batch_id,
                from_=radio_started_from(state),
            )
            return play_track_at(token, state, 0)
        return advance_track(token, state)

    if action == "previous":
        queue = state.get("queue", [])
        hist = state.get("history", [])
        while hist:
            prev_idx = hist.pop()
            if 0 <= prev_idx < len(queue) and prev_idx != state.get("index", 0):
                state["history"] = hist
                save_state(state)
                return play_track_at(token, state, prev_idx, record_history=False)
        cur_idx = state.get("index", 0)
        if cur_idx > 0:
            return play_track_at(token, state, cur_idx - 1, record_history=False)
        if state.get("playMode") == "loop" and queue:
            return play_track_at(token, state, len(queue) - 1, record_history=False)
        return play_track_at(token, state, 0, record_history=False)

    if action == "cycle_mode_to" and value in ("sequential", "loop", "shuffle"):
        state["playMode"] = value
        save_state(state)
        labels = {
            "sequential": "Режим: Поочерёдно",
            "loop": "Режим: По кругу",
            "shuffle": "Режим: Вперемешку",
        }
        return labels.get(value, "")

    if action == "cycle_mode":
        order = ["sequential", "loop", "shuffle"]
        cur = state.get("playMode", "sequential")
        nxt = order[(order.index(cur) + 1) % len(order)] if cur in order else "sequential"
        state["playMode"] = nxt
        save_state(state)
        labels = {
            "sequential": "Режим: Поочерёдно",
            "loop": "Режим: По кругу",
            "shuffle": "Режим: Вперемешку",
        }
        return labels.get(nxt, "")

    if action == "set_mode" and value in ("sequential", "loop", "shuffle"):
        state["playMode"] = value
        save_state(state)
        return ""

    if action == "seek" and value is not None:
        try:
            sec = max(0.0, float(value) / 1_000_000.0)
            dur = mpv_prop("duration", 0.0) or ((state.get("currentTrack") or {}).get("durationMs", 0) / 1000.0)
            if dur and dur > 2.0:
                sec = min(sec, float(dur) - 1.5)
            state["seekGuardTs"] = time.time()
            save_state(state)
            mpv_ipc(["seek", sec, "absolute"])
        except ValueError:
            pass
        return ""

    if action == "volume" and value is not None:
        try:
            vol = max(0.0, min(1.0, float(value)))
            state["volume"] = vol
            save_state(state)
            mpv_ipc(["set_property", "volume", int(round(vol * 100))])
        except ValueError:
            pass
        return ""

    if action == "set_eq":
        preset = str(value or "off")
        if preset not in EQ_PRESETS:
            return "Неизвестный пресет эквалайзера"
        state["eqPreset"] = preset
        save_state(state)
        apply_eq_to_all(state)
        return "" if preset == "off" else f"Эквалайзер: {EQ_PRESETS[preset]['label']}"

    if action == "open_system_eq":
        return open_system_eq_action()

    if action == "like":
        track = state.get("currentTrack") or {}
        tid = track.get("id")
        uid = get_uid(token, state)
        if not tid or not uid:
            return "Нет активного трека"
        liked_ids = get_liked_ids(token, uid, state, force=True)
        disliked_ids = get_disliked_ids(token, uid, state)
        if tid in liked_ids:
            res = ym_request(f"/users/{uid}/likes/tracks/remove", token, method="POST", data={"track-ids": tid})
            if _api_error(res):
                return "Не удалось убрать из «Мне нравится»"
            liked_ids.discard(tid)
            msg = "Удалено из «Мне нравится»"
        else:
            res = ym_request(f"/users/{uid}/likes/tracks/add-multiple", token, method="POST", data={"track-ids": tid})
            if _api_error(res):
                return "Не удалось добавить в «Мне нравится»"
            liked_ids.add(tid)
            msg = "Добавлено в «Мне нравится»"
            # Сервер при лайке сам снимает «Не рекомендовать».
            disliked_ids.discard(tid)
        state["likedIds"] = list(liked_ids)
        state["likesTs"] = time.time()
        state.pop("likesFailTs", None)
        state.pop("likesFailToken", None)
        state["dislikedIds"] = list(disliked_ids)
        state["dislikesTs"] = time.time()
        save_state(state)
        return msg

    if action == "dislike":
        track = state.get("currentTrack") or {}
        tid = track.get("id")
        uid = get_uid(token, state)
        if not tid or not uid:
            return "Нет активного трека"
        disliked_ids = get_disliked_ids(token, uid, state, force=True)
        if tid in disliked_ids:
            res = ym_request(f"/users/{uid}/dislikes/tracks/remove", token, method="POST", data={"track-ids": tid})
            if _api_error(res):
                return "Не удалось отменить «Не рекомендовать»"
            disliked_ids.discard(tid)
            msg = "Отменено «Не рекомендовать»"
        else:
            res = ym_request(f"/users/{uid}/dislikes/tracks/add-multiple", token, method="POST", data={"track-ids": tid})
            if _api_error(res):
                return "Не удалось добавить в «Не рекомендовать»"
            disliked_ids.add(tid)
            msg = "Трек больше не будет рекомендоваться"
            # Сервер при «Не рекомендовать» сам снимает лайк.
            liked_ids = set(state.get("likedIds") or [])
            liked_ids.discard(tid)
            state["likedIds"] = list(liked_ids)
            state["likesTs"] = time.time()
            state.pop("likesFailTs", None)
            state.pop("likesFailToken", None)
        state["dislikedIds"] = list(disliked_ids)
        state["dislikesTs"] = time.time()
        state.pop("dislikesFailTs", None)
        state.pop("dislikesFailToken", None)
        save_state(state)
        # Сразу пропускаем текущий трек, чтобы он больше не звучал в этой волне.
        adv_err = advance_track(token, state)
        if adv_err:
            msg += "; " + adv_err
        return msg

    if action == "download":
        track = state.get("currentTrack") or {}
        tid = track.get("id")
        if not tid:
            return "Нет активного трека"
        url = get_track_mp3_url(token, tid)
        if not url:
            return "Не удалось получить ссылку"
        try:
            out_dir = os.path.expanduser(download_dir)
            os.makedirs(out_dir, exist_ok=True)
            safe_name = re.sub(r'[\\/:*?"<>|]', "_", f"{track.get('artist', '')} - {track.get('title', '')}".strip() or f"track_{tid}")
            dest = os.path.join(out_dir, f"{safe_name}.mp3")
            urllib.request.urlretrieve(url, dest)
            return f"Сохранено: {safe_name}.mp3"
        except Exception:
            return "Ошибка загрузки"

    return ""


def daemon_socket_path() -> str:
    base = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    if not os.path.isdir(base) or not os.access(base, os.W_OK):
        base = "/tmp"
    return os.path.join(base, f"ymusicd_{os.getuid()}.sock")


def _daemon_connect(timeout: float = 0.4):
    path = daemon_socket_path()
    if not os.path.exists(path):
        return None
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect(path)
        return s
    except Exception:
        try:
            s.close()
        except Exception:
            pass
        return None


def _start_daemon() -> None:
    try:
        subprocess.Popen(
            [sys.executable, os.path.abspath(__file__), "--daemon"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception as exc:
        diag("daemon_spawn_error", err=type(exc).__name__)


def daemon_call(request: dict, timeout: float = 10.0) -> tuple[bool, dict | None]:
    """Возвращает (запрос_был_отправлен, ответ)."""
    s = _daemon_connect(0.4)
    if s is None:
        _start_daemon()
        for _ in range(30):
            time.sleep(0.05)
            s = _daemon_connect(0.4)
            if s is not None:
                break
        if s is None:
            return False, None
    try:
        s.settimeout(timeout)
        s.sendall((json.dumps(request, ensure_ascii=False) + "\n").encode("utf-8"))
    except Exception as exc:
        diag("daemon_client_error", action=request.get("action", ""), err=type(exc).__name__)
        try:
            s.close()
        except Exception:
            pass
        return False, None
    try:
        buf = b""
        deadline = time.time() + timeout
        while b"\n" not in buf:
            remaining = deadline - time.time()
            if remaining <= 0:
                raise TimeoutError("daemon response timeout")
            s.settimeout(remaining)
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
        line = buf.split(b"\n", 1)[0].decode("utf-8", errors="replace")
        if not line.strip():
            return True, None
        data = json.loads(line)
        return True, data if isinstance(data, dict) else None
    except Exception as exc:
        diag("daemon_client_error", action=request.get("action", ""), err=type(exc).__name__)
        return True, None
    finally:
        try:
            s.close()
        except Exception:
            pass


def run_daemon() -> None:
    global ACTIVE_SOCK
    daemon_lock = None
    try:
        _ensure_cache_dir()
        fd = os.open(DAEMON_LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o600)
        daemon_lock = os.fdopen(fd, "r+")
        try:
            os.chmod(DAEMON_LOCK_FILE, 0o600)
        except Exception:
            pass
        fcntl.flock(daemon_lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except Exception:
        diag("daemon_lock_busy")
        if daemon_lock is not None:
            try:
                daemon_lock.close()
            except Exception:
                pass
        return

    path = daemon_socket_path()
    try:
        if os.path.exists(path):
            os.unlink(path)
    except Exception:
        pass
    server = None
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(path)
        try:
            os.chmod(path, 0o600)
        except Exception:
            pass
        server.listen(8)
        server.settimeout(0.5)
    except Exception as exc:
        if server is not None:
            try:
                server.close()
            except Exception:
                pass
        diag("daemon_start_error", err=type(exc).__name__)
        try:
            daemon_lock.close()
        except Exception:
            pass
        return

    lock = acquire_state_lock(2.0)
    try:
        state = load_state()
    finally:
        release_state_lock(lock)
    ACTIVE_SOCK = MPV_SOCKS[int(state.get("activeSlot", 0) or 0) % 2]
    token = ""
    pending_msg = ""
    last_tick = 0.0
    last_request = time.time()
    diag("daemon_started", pid=os.getpid())
    try:
        while True:
            try:
                conn, _ = server.accept()
            except socket.timeout:
                conn = None
            except Exception:
                break
            if conn is not None:
                req = None
                try:
                    conn.settimeout(2.0)
                    buf = b""
                    while b"\n" not in buf and len(buf) < 65536:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                    line = buf.split(b"\n", 1)[0].decode("utf-8", errors="replace")
                    req = json.loads(line) if line.strip() else None
                except Exception:
                    req = None
                if isinstance(req, dict):
                    if req.get("action") == "__shutdown__":
                        try:
                            conn.close()
                        except Exception:
                            pass
                        break
                    req_token = str(req.get("token") or "").strip()
                    if req_token:
                        token = req_token
                    action = str(req.get("action") or "")
                    value = req.get("value")
                    download_dir = str(req.get("download_dir") or "~/Music/YandexMusic")
                    extra_out = {}
                    msg = ""
                    resp = None
                    if token:
                        try:
                            if action:
                                msg = handle_standalone_action(action, value, token, download_dir, state, extra_out)
                            if not msg and pending_msg:
                                msg = pending_msg
                                pending_msg = ""
                            resp = build_standalone_status(token, state, msg, extra_out, allow_auto_advance=False)
                        except Exception as exc:
                            diag("daemon_action_error", action=action, err=type(exc).__name__, msg=str(exc)[:200])
                            try:
                                resp = build_standalone_status(token, state, "Ошибка действия", {}, allow_auto_advance=False)
                            except Exception:
                                resp = None
                    if resp is not None:
                        try:
                            conn.sendall((json.dumps(resp, ensure_ascii=False) + "\n").encode("utf-8"))
                        except Exception:
                            pass
                    last_request = time.time()
                try:
                    conn.close()
                except Exception:
                    pass
            now = time.time()
            if token and now - last_tick >= DAEMON_TICK_INTERVAL:
                last_tick = now
                try:
                    tick_err = auto_advance_tick(token, state)
                    if tick_err and not pending_msg:
                        pending_msg = tick_err
                except Exception as exc:
                    diag("daemon_tick_error", err=type(exc).__name__)
            if now - last_request > DAEMON_IDLE_EXIT and not state.get("wantPlay"):
                break
    finally:
        try:
            server.close()
        except Exception:
            pass
        try:
            os.unlink(path)
        except Exception:
            pass
        try:
            daemon_lock.close()
        except Exception:
            pass
        diag("daemon_stopped")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--action", default="")
    parser.add_argument("--value", default=None)
    parser.add_argument("--token", default="")
    parser.add_argument("--download-dir", default="~/Music/YandexMusic")
    parser.add_argument("--fade-old", default="")
    parser.add_argument("--fade-new", default="")
    parser.add_argument("--fade-vol", type=int, default=70)
    parser.add_argument("--fade-gen", default="")
    parser.add_argument("--daemon", action="store_true")
    args = parser.parse_args()

    if args.daemon:
        run_daemon()
        return

    if args.fade_old and args.fade_new:
        run_crossfade_worker(args.fade_old, args.fade_new, args.fade_vol, args.fade_gen)
        return

    token = args.token.strip()
    if args.action == "check_token":
        if not token:
            print(json.dumps({"ok": False, "error": "Токен пуст"}, ensure_ascii=False))
            return
        acc = ym_request("/account/status", token)
        account = (acc or {}).get("result", {}).get("account", {})
        login = account.get("login") or account.get("displayName") or ""
        uid = account.get("uid")
        if uid:
            print(json.dumps({"ok": True, "login": login or str(uid)}, ensure_ascii=False))
        else:
            print(json.dumps({"ok": False, "error": "Неверный или просроченный токен"}, ensure_ascii=False))
        return

    if args.action == "open_url" and args.value:
        try:
            subprocess.Popen(
                ["xdg-open", args.value],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
            print(json.dumps({"ok": True}))
        except Exception:
            print(json.dumps({"ok": False}))
        return

    if token:
        handled, resp = daemon_call(
            {"token": token, "action": args.action, "value": args.value, "download_dir": args.download_dir},
            timeout=30.0 if args.action else 10.0,
        )
        if handled and resp is not None:
            print(json.dumps(resp, ensure_ascii=False))
            return
        if handled and resp is None and args.action:
            state = load_state()
            print(json.dumps(
                build_standalone_status(token, state, "Плеер не отвечает, попробуйте ещё раз", {}, allow_auto_advance=False),
                ensure_ascii=False,
            ))
            return

    state = load_state()
    global ACTIVE_SOCK
    ACTIVE_SOCK = MPV_SOCKS[int(state.get("activeSlot", 0) or 0) % 2]
    legacy_sock = f"/tmp/ymusic_mpv_{os.getuid()}.sock"
    if os.path.exists(legacy_sock):
        mpv_ipc(["quit"], sock=legacy_sock)

    if token:
        msg = ""
        extra_out: dict = {}
        if args.action:
            lock = acquire_state_lock(5.0)
            if lock is None:
                diag("action_lock_timeout", action=args.action)
                print(json.dumps(
                    build_standalone_status(token, state, "Плеер занят, попробуйте ещё раз", {}, allow_auto_advance=False),
                    ensure_ascii=False,
                ))
                return
            try:
                fresh = load_state()
                state.clear()
                state.update(fresh)
                ACTIVE_SOCK = MPV_SOCKS[int(state.get("activeSlot", 0) or 0) % 2]
                msg = handle_standalone_action(args.action, args.value, token, args.download_dir, state, extra_out)
            finally:
                release_state_lock(lock)
        print(json.dumps(build_standalone_status(token, state, msg, extra_out, allow_auto_advance=(args.action == "")), ensure_ascii=False))
        return

    svc, meta = find_mpris_service()
    mpris_msg = ""
    if args.action == "open_system_eq":
        mpris_msg = open_system_eq_action()
    qdbus = qdbus_bin() or "qdbus6"
    if svc and args.action:
        if args.action == "play":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Play"])
        elif args.action == "pause":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Pause"])
        elif args.action == "stop":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Stop"])
        elif args.action == "next":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Next"])
        elif args.action == "previous":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Previous"])
        elif args.action == "station":
            run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Next"])
            mpris_msg = "Трек переключён (для точного выбора волны нужен OAuth-токен)"
        elif args.action == "volume" and args.value is not None:
            try:
                vol_val = max(0.0, min(1.0, float(args.value)))
            except (TypeError, ValueError):
                vol_val = None
            if vol_val is not None:
                gdbus = shutil.which("gdbus")
                if gdbus:
                    run_cmd([gdbus, "call", "--session", "--dest", svc, "--object-path", MPRIS_PATH,
                             "--method", "org.freedesktop.DBus.Properties.Set", PLAYER_IFACE, "Volume", f"<double {vol_val:.4f}>"])

    if not svc:
        track = state.get("currentTrack") or {}
        sys_eq = system_eq_info()
        print(json.dumps(_base_status(
            state, sys_eq,
            mode="none", active=False, has_token=False, status="Stopped",
            title=track.get("title", ""), artist=track.get("artist", ""), album=track.get("album", ""),
            volume=0.7, eq_available=False,
            message=mpris_msg or ("Укажите OAuth-токен в настройках для автономной работы" if args.action else ""),
        ), ensure_ascii=False))
        return

    rc_s, status = run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.PlaybackStatus"])
    _, pos_s = run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Position"])
    _, vol_s = run_cmd([qdbus, svc, MPRIS_PATH, f"{PLAYER_IFACE}.Volume"])
    sys_eq = system_eq_info()
    mpris_status = _base_status(
        state, sys_eq,
        mode="mpris", active=True, has_token=False,
        status=status if rc_s == 0 else "Stopped",
        title=meta.get("xesam:title", "") or "Без названия",
        artist=meta.get("xesam:artist", "") or "Яндекс Музыка",
        album=meta.get("xesam:album", ""), art_url=meta.get("mpris:artUrl", ""),
        length_us=_safe_int(meta.get("mpris:length", "0") or 0),
        position_us=_safe_int(pos_s), volume=_safe_float(vol_s, 1.0),
        eq_available=False, message=mpris_msg,
    )
    mpris_status["recentArtists"] = (state.get("recentArtists") or [])[:10]
    print(json.dumps(mpris_status, ensure_ascii=False))


if __name__ == "__main__":
    _started = time.time()
    try:
        main()
    except Exception as exc:
        diag("invoke_crash", err=type(exc).__name__, msg=str(exc)[:200], argv=_diag_argv(sys.argv[1:]))
        raise
    finally:
        dur_ms = int((time.time() - _started) * 1000)
        if dur_ms >= 1000:
            diag("invoke_slow", dur_ms=dur_ms, argv=_diag_argv(sys.argv[1:]))
