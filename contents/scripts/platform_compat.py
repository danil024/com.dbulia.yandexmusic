#!/usr/bin/env python3
"""Кроссплатформенные примитивы для ядра Яндекс Музыки.

Слой изолирует ОС-зависимые вещи: пути, блокировки файлов, IPC-сокеты,
запуск процессов, открытие URL, поиск mpv и системного эквалайзера.
Пока реализованы Linux, macOS и Windows (с graceful fallback там, где
платформенная интеграция недоступна).
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import webbrowser

IS_WINDOWS = os.name == "nt"
IS_MACOS = sys.platform == "darwin"
IS_LINUX = sys.platform.startswith("linux")

try:
    import fcntl
except ImportError:  # Windows
    fcntl = None

try:
    import msvcrt
except ImportError:  # POSIX
    msvcrt = None

APP_DIR_NAME = "com.dbulia.yandexmusic"


def current_uid() -> int:
    getuid = getattr(os, "getuid", None)
    if callable(getuid):
        try:
            return int(getuid())
        except Exception:
            pass
    name = os.environ.get("USERNAME") or os.environ.get("USER") or "user"
    return int(hashlib.md5(name.encode("utf-8", errors="replace")).hexdigest()[:8], 16) % 100000


def cache_dir() -> str:
    if IS_WINDOWS:
        base = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
        return os.path.join(base, APP_DIR_NAME, "cache")
    if IS_MACOS:
        return os.path.join(os.path.expanduser("~/Library/Caches"), APP_DIR_NAME)
    base = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    return os.path.join(base, APP_DIR_NAME)


def config_dir() -> str:
    if IS_WINDOWS:
        base = os.environ.get("APPDATA") or os.path.expanduser("~")
        return os.path.join(base, APP_DIR_NAME)
    if IS_MACOS:
        return os.path.join(os.path.expanduser("~/Library/Application Support"), APP_DIR_NAME)
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, APP_DIR_NAME)


def runtime_dir() -> str:
    if IS_LINUX:
        base = os.environ.get("XDG_RUNTIME_DIR")
        if base and os.path.isdir(base) and os.access(base, os.W_OK):
            return base
    return tempfile.gettempdir()


def daemon_socket_path() -> str:
    return os.path.join(runtime_dir(), f"ymusicd_{current_uid()}.sock")


def mpv_socket_path(slot: int) -> str:
    if IS_WINDOWS:
        # AF_UNIX на Windows поддерживается Python >= 3.9; держим путь коротким.
        return os.path.join(tempfile.gettempdir(), f"ymusic_mpv_{current_uid()}_{slot}.sock")
    return f"/tmp/ymusic_mpv_{current_uid()}_{slot}.sock"


def chmod_safe(path: str, mode: int = 0o600) -> None:
    if IS_WINDOWS:
        return
    try:
        os.chmod(path, mode)
    except Exception:
        pass


def lock_file(handle, blocking: bool = True) -> bool:
    """Блокировка файла для межпроцессной синхронизации (POSIX flock / Windows msvcrt)."""
    if handle is None:
        return False
    if fcntl is not None:
        try:
            flags = fcntl.LOCK_EX if blocking else (fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.flock(handle.fileno(), flags)
            return True
        except OSError:
            return False
    if msvcrt is not None:
        try:
            handle.seek(0, os.SEEK_END)
            if handle.tell() == 0:
                handle.write("\0")
                handle.flush()
            handle.seek(0)
            mode = msvcrt.LK_LOCK if blocking else msvcrt.LK_NBLCK
            msvcrt.locking(handle.fileno(), mode, 1)
            return True
        except OSError:
            return False
    return False


def unlock_file(handle) -> None:
    if handle is None:
        return
    try:
        if fcntl is not None:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        elif msvcrt is not None:
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)
    except Exception:
        pass


def detached_popen_kwargs() -> dict:
    """Аргументы Popen для отсоединённого фонового процесса на всех ОС."""
    kwargs = {
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
        "stdin": subprocess.DEVNULL,
    }
    if IS_WINDOWS:
        flags = 0
        for name in ("DETACHED_PROCESS", "CREATE_NO_WINDOW"):
            flags |= getattr(subprocess, name, 0)
        if flags:
            kwargs["creationflags"] = flags
    else:
        kwargs["start_new_session"] = True
    return kwargs


def open_url(url: str) -> bool:
    try:
        if IS_WINDOWS and hasattr(os, "startfile"):
            os.startfile(url)  # type: ignore[attr-defined]
            return True
    except Exception:
        pass
    try:
        return bool(webbrowser.open(url))
    except Exception:
        return False


def find_mpv() -> str | None:
    env = os.environ.get("YMUSIC_MPV")
    if env and os.path.exists(env):
        return env
    names = ["mpv.exe", "mpv.com"] if IS_WINDOWS else ["mpv"]
    search_dirs = []
    meipass = getattr(sys, "_MEIPASS", None)
    if meipass:
        search_dirs.extend([meipass, os.path.join(meipass, "bin"), os.path.join(meipass, "mpv")])
    here = os.path.dirname(os.path.abspath(__file__))
    search_dirs.extend([here, os.path.join(here, "bin"), os.path.dirname(here)])
    for directory in search_dirs:
        for name in names:
            candidate = os.path.join(directory, name)
            if os.path.isfile(candidate) and (IS_WINDOWS or os.access(candidate, os.X_OK)):
                return candidate
    return shutil.which("mpv")


def self_command_prefix(script_path: str) -> list[str]:
    """Команда для перезапуска этого же скрипта (в т.ч. из frozen-сборки)."""
    if getattr(sys, "frozen", False):
        return [sys.executable]
    return [sys.executable, script_path]


def _first_existing(paths: list[str]) -> str | None:
    for raw in paths:
        try:
            path = os.path.expanduser(os.path.expandvars(raw))
        except Exception:
            continue
        if path and os.path.exists(path):
            return path
    return None


def system_eq_candidates() -> tuple[list[tuple[str, list[str]]], str]:
    """Кандидаты системного эквалайзера для текущей ОС + подсказка по установке."""
    if IS_WINDOWS:
        program_files = [
            os.environ.get("ProgramFiles", r"C:\Program Files"),
            os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
        ]
        candidates: list[tuple[str, list[str]]] = []
        eq_apo = _first_existing([
            os.path.join(pf, "EqualizerAPO", "Editor.exe") for pf in program_files if pf
        ])
        if eq_apo:
            candidates.append(("Equalizer APO", [eq_apo]))
        fxsound = _first_existing([
            os.path.join(pf, "FxSound", "FxSound.exe") for pf in program_files if pf
        ])
        if fxsound:
            candidates.append(("FxSound", [fxsound]))
        for name, cmds in [
            ("Equalizer APO", ["equalizerapo"]),
            ("FxSound", ["fxsound"]),
            ("Peace", ["peace"]),
        ]:
            found = shutil.which(cmds[0])
            if found:
                candidates.append((name, [found]))
        hint = (
            "Системный эквалайзер не найден. Рекомендуется Equalizer APO (с Peace GUI) или FxSound. "
            "Установите приложение и откройте этот пункт снова. "
            "Встроенные пресеты эквалайзера работают без него."
        )
        return candidates, hint

    if IS_MACOS:
        candidates = []
        for name, app_paths in [
            ("eqMac", ["/Applications/eqMac.app", os.path.expanduser("~/Applications/eqMac.app")]),
            ("SoundSource", ["/Applications/SoundSource.app", os.path.expanduser("~/Applications/SoundSource.app")]),
            ("Background Music", ["/Applications/Background Music.app", os.path.expanduser("~/Applications/Background Music.app")]),
        ]:
            path = _first_existing(app_paths)
            if path:
                candidates.append((name, ["open", path]))
        hint = (
            "Системный эквалайзер не найден. Рекомендуется eqMac, SoundSource или Background Music для macOS. "
            "Установите приложение и откройте этот пункт снова. "
            "Встроенные пресеты эквалайзера работают без него."
        )
        return candidates, hint

    candidates = [
        ("Easy Effects", ["easyeffects"]),
        ("PulseEffects", ["pulseeffects"]),
        ("JamesDSP", ["jamesdsp"]),
    ]
    found_candidates = []
    for name, cmd in candidates:
        path = shutil.which(cmd[0])
        if path:
            found_candidates.append((name, [path]))
    hint = (
        "Системный эквалайзер не найден. Рекомендуется Easy Effects (для PipeWire). "
        "Установите Easy Effects через менеджер пакетов вашего дистрибутива или как Flatpak "
        "(com.github.wwmm.easyeffects), затем откройте этот пункт снова. "
        "Также поддерживаются JamesDSP и PulseEffects."
    )
    return found_candidates, hint


def run_cmd_text(cmd: list[str], timeout: float = 2.0) -> tuple[int, str]:
    try:
        res = subprocess.run(
            cmd, capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=timeout,
        )
        return res.returncode, res.stdout.strip()
    except Exception:
        return 1, ""
