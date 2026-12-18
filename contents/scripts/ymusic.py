#!/usr/bin/env python3
import argparse
import fcntl
import hashlib
import json
import os
import random
import re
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
ADVANCE_RETRY_COOLDOWN = 20.0  # пауза после неудачного перехода, чтобы не крутить волну каждые 2 с
MPV_SOCKS = [
    f"/tmp/ymusic_mpv_{os.getuid()}_0.sock",
    f"/tmp/ymusic_mpv_{os.getuid()}_1.sock",
]
ACTIVE_SOCK = MPV_SOCKS[0]
YM_API = "https://api.music.yandex.net"

MPRIS_PATH = "/org/mpris/MediaPlayer2"
PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"

MOOD_ENERGY_MAP = {
    "user:onyourwave": "all",
    "mood:energetic": "active",
    "mood:happy": "fun",
    "mood:calm": "calm",
    "mood:sad": "sad",
}


def diag(event: str, **fields) -> None:
    """Append a bounded JSON diagnostics record. Never raises, never logs tokens."""
    try:
        rec = {"ts": round(time.time(), 3), "pid": os.getpid(), "event": event}
        rec.update(fields)
        line = json.dumps(rec, ensure_ascii=False, separators=(",", ":")) + "\n"
        os.makedirs(CACHE_DIR, exist_ok=True)
        with open(DIAG_FILE, "a", encoding="utf-8") as f:
            fcntl.flock(f.fileno(), fcntl.LOCK_EX)
            try:
                f.write(line)
                f.flush()
                if f.tell() > DIAG_MAX_BYTES:
                    f.seek(0)
                    kept = f.readlines()[-DIAG_MAX_LINES:]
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
        if arg == "--token" and i + 1 < len(argv):
            out.append("--token=<redacted>")
            skip = True
            continue
        out.append(arg if len(arg) <= 80 else arg[:80] + "...")
    return out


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
    try:
        os.makedirs(CACHE_DIR, exist_ok=True)
        tmp = STATE_FILE + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(state, f, ensure_ascii=False)
        os.replace(tmp, STATE_FILE)
        diag("state_saved", keys=len(state), index=state.get("index"), station=state.get("station", "")[:60])
    except Exception as exc:
        diag("state_save_error", err=type(exc).__name__)


def acquire_state_lock(wait: float = 0.0):
    started = time.time()
    deadline = started + max(0.0, wait)
    attempts = 0
    while True:
        attempts += 1
        handle = None
        try:
            os.makedirs(CACHE_DIR, exist_ok=True)
            handle = open(LOCK_FILE, "w")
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


def mpv_ipc(command: list, sock: str | None = None) -> dict | None:
    target = sock or ACTIVE_SOCK
    name = str(command[0]) if command else ""
    if len(command) > 1 and name in ("get_property", "set_property"):
        name += ":" + str(command[1])
    if not os.path.exists(target):
        diag("mpv_ipc_missing", cmd=name, sock=os.path.basename(target))
        return None
    started = time.time()
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(1.0)
            s.connect(target)
            payload = (json.dumps({"command": command}) + "\n").encode("utf-8")
            s.sendall(payload)
            buf = b""
            while b"\n" not in buf:
                chunk = s.recv(4096)
                if not chunk:
                    break
                buf += chunk
            line = buf.split(b"\n", 1)[0].decode("utf-8", errors="replace")
            result = json.loads(line) if line else None
        dur = time.time() - started
        if dur >= 0.3:
            diag("mpv_ipc_slow", cmd=name, dur_ms=int(dur * 1000), sock=os.path.basename(target))
        return result
    except Exception as exc:
        diag("mpv_ipc_error", cmd=name, err=type(exc).__name__,
             dur_ms=int((time.time() - started) * 1000), sock=os.path.basename(target))
        return None


def ensure_mpv(initial_vol: float = 0.7, sock: str | None = None) -> bool:
    target = sock or ACTIVE_SOCK
    if mpv_ipc(["get_property", "pid"], sock=target) is not None:
        return True
    try:
        if os.path.exists(target):
            os.unlink(target)
    except Exception:
        pass
    try:
        subprocess.Popen(
            [
                "mpv",
                "--no-video",
                "--idle=yes",
                "--really-quiet",
                "--audio-display=no",
                f"--volume={int(round(initial_vol * 100))}",
                f"--input-ipc-server={target}",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        for _ in range(25):
            time.sleep(0.08)
            if mpv_ipc(["get_property", "pid"], sock=target) is not None:
                return True
    except Exception:
        pass
    return False


def mpv_prop(name: str, default=None, sock: str | None = None):
    res = mpv_ipc(["get_property", name], sock=sock)
    if res and res.get("error") == "success":
        return res.get("data", default)
    return default


def other_sock() -> str:
    return MPV_SOCKS[1] if ACTIVE_SOCK == MPV_SOCKS[0] else MPV_SOCKS[0]


def run_crossfade_worker(old_sock: str, new_sock: str, target_vol: int) -> None:
    # Wait up to 3.5s for new stream to start playing so there is zero silence gap
    for _ in range(44):
        if mpv_prop("idle-active", True, sock=new_sock) is False:
            pos = mpv_prop("time-pos", 0.0, sock=new_sock)
            if pos is not None and float(pos) >= 0.0:
                break
        time.sleep(0.08)

    steps = 20
    for i in range(1, steps + 1):
        t = i / steps
        smooth = t * t * (3.0 - 2.0 * t)
        v_new = int(round(target_vol * smooth))
        v_old = int(round(target_vol * (1.0 - smooth)))
        mpv_ipc(["set_property", "volume", v_new], sock=new_sock)
        mpv_ipc(["set_property", "volume", v_old], sock=old_sock)
        time.sleep(0.1)

    mpv_ipc(["set_property", "volume", target_vol], sock=new_sock)
    mpv_ipc(["stop"], sock=old_sock)


def ym_request(path: str, token: str, method: str = "GET", data: dict | None = None, json_body: dict | None = None) -> dict | None:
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
            result = json.loads(resp.read().decode("utf-8"))
        dur = time.time() - started
        if dur >= 0.5:
            diag("ym_request_slow", path=path, method=method, dur_ms=int(dur * 1000), ok=True)
        return result
    except Exception as exc:
        diag("ym_request_error", path=path, method=method, err=type(exc).__name__,
             dur_ms=int((time.time() - started) * 1000))
        return None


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


def send_transition_feedback(token: str, state: dict, queue: list, prev_idx: int | None) -> None:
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
    finished = duration > 5.0 and played >= duration - 5.0
    send_rotor_feedback(
        token,
        rotor_station,
        "trackFinished" if finished else "skip",
        batch_id=batch_id,
        track_id=prev_track.get("id"),
        total_played_seconds=played,
    )


def get_uid(token: str, state: dict) -> str | None:
    if state.get("uid") and state.get("uidToken") == hashlib.sha1(token.encode()).hexdigest()[:12]:
        return str(state["uid"])
    acc = ym_request("/account/status", token)
    uid = str(acc.get("result", {}).get("account", {}).get("uid", "")) if acc else ""
    if uid:
        state["uid"] = uid
        state["uidToken"] = hashlib.sha1(token.encode()).hexdigest()[:12]
        save_state(state)
    return uid or None


def get_liked_ids(token: str, uid: str, state: dict, force: bool = False) -> set[str]:
    now = time.time()
    if not force and now - state.get("likesTs", 0) < 60 and isinstance(state.get("likedIds"), list):
        return set(state["likedIds"])
    res = ym_request(f"/users/{uid}/likes/tracks", token)
    liked = []
    if res:
        for item in res.get("result", {}).get("library", {}).get("tracks", []):
            tid = str(item.get("id", ""))
            if tid:
                liked.append(tid)
        state["likedIds"] = liked
        state["likesTs"] = now
        save_state(state)
    return set(liked)


def get_disliked_ids(token: str, uid: str, state: dict, force: bool = False) -> set[str]:
    now = time.time()
    if not force and now - state.get("dislikesTs", 0) < 60 and isinstance(state.get("dislikedIds"), list):
        return set(state["dislikedIds"])
    res = ym_request(f"/users/{uid}/dislikes/tracks", token)
    disliked = []
    if res:
        for item in res.get("result", {}).get("library", {}).get("tracks", []):
            tid = str(item.get("id", ""))
            if tid:
                disliked.append(tid)
        state["dislikedIds"] = disliked
        state["dislikesTs"] = now
        save_state(state)
    return set(disliked)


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


def fetch_user_collections(token: str, uid: str, state: dict) -> list[dict]:
    now = time.time()
    if now - state.get("collectionsTs", 0) < 120 and isinstance(state.get("collections"), list):
        return state["collections"]
    cols = [{"id": "likes", "title": "Мне нравится", "count": len(state.get("likedIds", []))}]
    res = ym_request(f"/users/{uid}/playlists/list", token)
    if res:
        for pl in res.get("result", []):
            kind = pl.get("kind")
            title = pl.get("title")
            if kind is not None and title:
                cols.append({
                    "id": str(kind),
                    "title": title,
                    "count": int(pl.get("trackCount", 0) or 0),
                })
    state["collections"] = cols[:20]
    state["collectionsTs"] = now
    save_state(state)
    return state["collections"]


def fetch_collection_tracks(token: str, uid: str, col_id: str) -> list[dict]:
    raw_tracks = []
    if col_id == "likes":
        res = ym_request(f"/users/{uid}/likes/tracks", token)
        tids = [str(item.get("id", "")) for item in (res or {}).get("result", {}).get("library", {}).get("tracks", []) if item.get("id")][:50]
        if tids:
            tr_res = ym_request("/tracks", token, method="POST", data={"track-ids": ",".join(tids)})
            raw_tracks = (tr_res or {}).get("result", [])
    else:
        res = ym_request(f"/users/{uid}/playlists/{urllib.parse.quote(col_id)}", token)
        for item in (res or {}).get("result", {}).get("tracks", [])[:50]:
            if item.get("track"):
                raw_tracks.append(item["track"])

    tracks = []
    for t in raw_tracks:
        tid = str(t.get("id", ""))
        if not tid:
            continue
        artists = ", ".join(a.get("name", "") for a in t.get("artists", []) if a.get("name"))
        albums = t.get("albums") or []
        album = albums[0].get("title", "") if albums else ""
        cover = t.get("coverUri", "")
        art_url = f"https://{cover.replace('%%', '400x400')}" if cover else ""
        tracks.append({
            "id": tid,
            "title": t.get("title", "Без названия"),
            "artist": artists or "Яндекс Музыка",
            "album": album,
            "artUrl": art_url,
            "durationMs": int(t.get("durationMs", 0) or 0),
        })
    return tracks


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
        artists = ", ".join(a.get("name", "") for a in t.get("artists", []) if a.get("name"))
        albums = t.get("albums") or []
        album = albums[0].get("title", "") if albums else ""
        cover = t.get("coverUri", "")
        art_url = f"https://{cover.replace('%%', '400x400')}" if cover else ""
        tracks.append({
            "id": tid,
            "title": t.get("title", "Без названия"),
            "artist": artists or "Яндекс Музыка",
            "album": album,
            "artUrl": art_url,
            "durationMs": int(t.get("durationMs", 0) or 0),
            "batchId": batch_id,
        })
    return tracks, batch_id, target_station


def _collect_fresh_tracks(tracks: list[dict], existing: set[str]) -> list[dict]:
    fresh = []
    for t in tracks or []:
        tid = str(t.get("id", ""))
        if tid and tid not in existing:
            existing.add(tid)
            fresh.append(t)
    return fresh


def play_track_at(token: str, state: dict, idx: int, record_history: bool = True) -> str:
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
            state["queue"] = queue
            idx = max(0, new_idx)

    track = state["queue"][idx]
    stream_url = get_track_mp3_url(token, track["id"])
    if not stream_url:
        return "Не удалось получить поток трека"

    if not ensure_mpv(state.get("volume", 0.7)):
        return "Не удалось запустить mpv"

    is_collection = str(state.get("station", "")).startswith("collection:")
    rotor_station = str(state.get("rotorStation") or "")
    if prev_idx is not None and prev_idx != idx:
        send_transition_feedback(token, state, state["queue"], prev_idx)

    if record_history and prev_idx is not None and prev_idx != idx and 0 <= prev_idx < len(state["queue"]):
        hist = state.get("history", [])
        hist.append(prev_idx)
        state["history"] = hist[-30:]

    global ACTIVE_SOCK
    target_vol = float(state.get("volume", 0.7))
    target_pct = int(round(target_vol * 100))
    old_playing = (mpv_prop("idle-active", True) is False) and (mpv_prop("pause", True) is False)

    if old_playing:
        old_sock = ACTIVE_SOCK
        new_slot = 1 - int(state.get("activeSlot", 0) or 0)
        new_sock = MPV_SOCKS[new_slot]
        if not ensure_mpv(0.0, sock=new_sock):
            return "Не удалось запустить mpv"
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
        if not ensure_mpv(target_vol):
            return "Не удалось запустить mpv"
        mpv_ipc(["set_property", "volume", target_pct])
        mpv_ipc(["loadfile", stream_url, "replace"])
        mpv_ipc(["set_property", "pause", False])

    state["index"] = idx
    state["wantPlay"] = True
    state["stopped"] = False
    state["currentTrack"] = track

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


def find_mpris_service() -> tuple[str | None, dict]:
    rc, services_raw = run_cmd(["qdbus6"])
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
        rc_m, meta_raw = run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Metadata"])
        if rc_m != 0 or not meta_raw:
            continue
        meta = {}
        for line in meta_raw.splitlines():
            if ": " in line:
                k, v = line.split(": ", 1)
                meta[k.strip()] = v.strip()
        url = meta.get("xesam:url", "")
        _, identity = run_cmd(["qdbus6", svc, MPRIS_PATH, "org.mpris.MediaPlayer2.Identity"])
        if "music.yandex." in url or "yandex" in identity.lower() or "yandex" in svc.lower():
            return svc, meta
    return None, {}


def advance_track(token: str, state: dict) -> str:
    queue = state.get("queue", [])
    if not queue:
        return "Очередь пуста"
    mode = state.get("playMode", "sequential")
    cur_idx = state.get("index", 0)
    station = str(state.get("station", "user:onyourwave"))

    def play(idx: int) -> str:
        state.pop("advanceFailTs", None)
        err = play_track_at(token, state, idx)
        if err:
            state["advanceFailTs"] = time.time()
            save_state(state)
        return err

    if mode == "shuffle" and len(queue) > 1:
        disliked = {str(x) for x in state.get("dislikedIds", [])}
        candidates = [i for i in range(len(queue))
                      if i != cur_idx and str(queue[i].get("id")) not in disliked]
        if not candidates:
            candidates = [i for i in range(len(queue)) if i != cur_idx]
        return play(random.choice(candidates))

    if mode == "loop":
        return play((cur_idx + 1) % len(queue))

    next_idx = cur_idx + 1
    if next_idx >= len(queue) and station.startswith("collection:"):
        mpv_ipc(["stop"])
        state["wantPlay"] = False
        state["stopped"] = True
        save_state(state)
        return ""
    return play(next_idx)


def build_standalone_status(token: str, state: dict, extra_msg: str = "", extra_data: dict | None = None, allow_auto_advance: bool = True) -> dict:
    track = state.get("currentTrack") or {}
    idle = mpv_prop("idle-active", True)
    eof = mpv_prop("eof-reached", False)
    seeking = mpv_prop("seeking", False)
    paused = mpv_prop("pause", True)
    pos_sec = mpv_prop("time-pos", 0.0) or 0.0
    dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
    now = time.time()
    in_seek_guard = (now - float(state.get("seekGuardTs", 0) or 0)) < 3.0
    in_fade_guard = (now - float(state.get("crossfadeGuardTs", 0) or 0)) < 5.0
    in_advance_cooldown = (now - float(state.get("advanceFailTs", 0) or 0)) < ADVANCE_RETRY_COOLDOWN
    near_end = (dur_sec > 10.0) and (pos_sec > 0.0) and ((float(dur_sec) - float(pos_sec)) <= 3.2)

    if allow_auto_advance:
        lock = acquire_state_lock()
        if lock is not None:
            try:
                fresh = load_state()
                state.clear()
                state.update(fresh)
                track = state.get("currentTrack") or track
                idle = mpv_prop("idle-active", True)
                eof = mpv_prop("eof-reached", False)
                seeking = mpv_prop("seeking", False)
                paused = mpv_prop("pause", True)
                pos_sec = mpv_prop("time-pos", 0.0) or 0.0
                dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
                now = time.time()
                in_seek_guard = (now - float(state.get("seekGuardTs", 0) or 0)) < 3.0
                in_fade_guard = (now - float(state.get("crossfadeGuardTs", 0) or 0)) < 5.0
                in_advance_cooldown = (now - float(state.get("advanceFailTs", 0) or 0)) < ADVANCE_RETRY_COOLDOWN
                near_end = (dur_sec > 10.0) and (pos_sec > 0.0) and ((float(dur_sec) - float(pos_sec)) <= 3.2)
                if not seeking and not in_seek_guard and not in_fade_guard and not in_advance_cooldown and state.get("wantPlay") and not state.get("stopped") and (idle is True or eof is True or near_end) and state.get("queue"):
                    old_idx = state.get("index")
                    err = advance_track(token, state)
                    diag("auto_advance", old_index=old_idx, new_index=state.get("index"),
                         idle=idle, eof=eof, near_end=near_end, err=(err or "")[:120])
                    if err and not extra_msg:
                        extra_msg = err
                    track = state.get("currentTrack") or track
                    idle = mpv_prop("idle-active", True)
                    paused = mpv_prop("pause", True)
                    pos_sec = mpv_prop("time-pos", 0.0) or 0.0
                    dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
            finally:
                release_state_lock(lock)

    if state.get("stopped") or not track:
        status = "Stopped"
    elif idle is False and paused is False:
        status = "Playing"
    elif idle is False and paused is True:
        status = "Paused"
    else:
        status = "Stopped"

    pos_sec = mpv_prop("time-pos", 0.0) or 0.0
    dur_sec = mpv_prop("duration", 0.0) or (track.get("durationMs", 0) / 1000.0)
    vol_pct = mpv_prop("volume", None)
    vol = (float(vol_pct) / 100.0) if vol_pct is not None else float(state.get("volume", 0.7))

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

    res_dict = {
        "mode": "standalone",
        "active": True,
        "hasToken": True,
        "status": status,
        "station": state.get("station", "user:onyourwave"),
        "title": track.get("title", ""),
        "artist": track.get("artist", ""),
        "album": track.get("album", ""),
        "artUrl": track.get("artUrl", ""),
        "lengthUs": int(float(dur_sec) * 1_000_000),
        "positionUs": int(float(pos_sec) * 1_000_000),
        "volume": max(0.0, min(1.0, vol)),
        "liked": liked,
        "disliked": disliked,
        "playMode": state.get("playMode", "sequential"),
        "collections": collections,
        "recentArtists": recent,
        "message": extra_msg,
    }
    if extra_data:
        res_dict.update(extra_data)
    return res_dict


def handle_standalone_action(action: str, value: str | None, token: str, download_dir: str, state: dict, extra_out: dict | None = None) -> str:
    state.pop("advanceFailTs", None)
    station = state.get("station", "user:onyourwave")

    if action == "collection_list" and value:
        uid = get_uid(token, state)
        if not uid:
            return "Ошибка аккаунта (проверь токен)"
        tracks = fetch_collection_tracks(token, uid, value)
        if not tracks:
            return "Список пуст или недоступен"
        state["previewColId"] = value
        state["previewTracks"] = tracks
        save_state(state)
        if extra_out is not None:
            extra_out["collectionTracks"] = tracks
            extra_out["collectionId"] = value
        return ""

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
            return play_track_at(token, state, state.get("index", 0))
        mpv_ipc(["set_property", "pause", False])
        state["wantPlay"] = True
        state["stopped"] = False
        save_state(state)
        return ""

    if action == "pause":
        mpv_ipc(["set_property", "pause", True])
        mpv_ipc(["stop"], sock=other_sock())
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
        save_state(state)
        return ""

    if action == "stop":
        mpv_ipc(["stop"])
        mpv_ipc(["stop"], sock=other_sock())
        state["wantPlay"] = False
        state["stopped"] = True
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
            liked_ids.discard(tid)
            msg = "Удалено из «Мне нравится»"
        else:
            res = ym_request(f"/users/{uid}/likes/tracks/add-multiple", token, method="POST", data={"track-ids": tid})
            liked_ids.add(tid)
            msg = "Добавлено в «Мне нравится»"
            # Сервер при лайке сам снимает «Не рекомендовать».
            disliked_ids.discard(tid)
        state["likedIds"] = list(liked_ids)
        state["likesTs"] = time.time()
        state["dislikedIds"] = list(disliked_ids)
        state["dislikesTs"] = time.time()
        if res is None:
            msg += " (ошибка API)"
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
            disliked_ids.discard(tid)
            msg = "Отменено «Не рекомендовать»"
        else:
            res = ym_request(f"/users/{uid}/dislikes/tracks/add-multiple", token, method="POST", data={"track-ids": tid})
            disliked_ids.add(tid)
            msg = "Трек больше не будет рекомендоваться"
            # Сервер при «Не рекомендовать» сам снимает лайк.
            liked_ids = set(state.get("likedIds") or [])
            liked_ids.discard(tid)
            state["likedIds"] = list(liked_ids)
            state["likesTs"] = time.time()
        state["dislikedIds"] = list(disliked_ids)
        state["dislikesTs"] = time.time()
        if res is None:
            msg += " (ошибка API)"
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


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--action", default="")
    parser.add_argument("--value", default=None)
    parser.add_argument("--token", default="")
    parser.add_argument("--download-dir", default="~/Music/YandexMusic")
    parser.add_argument("--fade-old", default="")
    parser.add_argument("--fade-new", default="")
    parser.add_argument("--fade-vol", type=int, default=70)
    args = parser.parse_args()

    if args.fade_old and args.fade_new:
        run_crossfade_worker(args.fade_old, args.fade_new, args.fade_vol)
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
                diag("action_without_lock", action=args.action)
            try:
                fresh = load_state()
                state.clear()
                state.update(fresh)
                msg = handle_standalone_action(args.action, args.value, token, args.download_dir, state, extra_out)
            finally:
                release_state_lock(lock)
        print(json.dumps(build_standalone_status(token, state, msg, extra_out, allow_auto_advance=(args.action == "")), ensure_ascii=False))
        return

    svc, meta = find_mpris_service()
    mpris_msg = ""
    if svc and args.action:
        if args.action == "play":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Play"])
        elif args.action == "pause":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Pause"])
        elif args.action == "stop":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Stop"])
        elif args.action == "next":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Next"])
        elif args.action == "previous":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Previous"])
        elif args.action == "station":
            run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Next"])
            mpris_msg = "Трек переключён (для точного выбора волны нужен OAuth-токен)"
        elif args.action == "volume" and args.value is not None:
            run_cmd(["gdbus", "call", "--session", "--dest", svc, "--object-path", MPRIS_PATH,
                     "--method", "org.freedesktop.DBus.Properties.Set", PLAYER_IFACE, "Volume", f"<double {float(args.value):.4f}>"])

    if not svc:
        track = state.get("currentTrack") or {}
        print(json.dumps({
            "mode": "none",
            "active": False,
            "hasToken": False,
            "status": "Stopped",
            "title": track.get("title", ""),
            "artist": track.get("artist", ""),
            "album": track.get("album", ""),
            "artUrl": "",
            "lengthUs": 0,
            "positionUs": 0,
            "volume": 0.7,
            "liked": False,
            "disliked": False,
            "message": "Укажите OAuth-токен в настройках для автономной работы" if args.action else "",
        }, ensure_ascii=False))
        return

    rc_s, status = run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.PlaybackStatus"])
    _, pos_s = run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Position"])
    _, vol_s = run_cmd(["qdbus6", svc, MPRIS_PATH, f"{PLAYER_IFACE}.Volume"])
    print(json.dumps({
        "mode": "mpris",
        "active": True,
        "hasToken": False,
        "status": status if rc_s == 0 else "Stopped",
        "title": meta.get("xesam:title", "") or "Без названия",
        "artist": meta.get("xesam:artist", "") or "Яндекс Музыка",
        "album": meta.get("xesam:album", ""),
        "artUrl": meta.get("mpris:artUrl", ""),
        "lengthUs": int(meta.get("mpris:length", "0") or 0),
        "positionUs": int(pos_s or 0),
        "volume": float(vol_s or 1.0),
        "liked": False,
        "disliked": False,
        "recentArtists": (state.get("recentArtists") or [])[:10],
        "message": mpris_msg,
    }, ensure_ascii=False))


if __name__ == "__main__":
    _started = time.time()
    diag("invoke_start", argv=_diag_argv(sys.argv[1:]))
    try:
        main()
    except Exception as exc:
        diag("invoke_crash", err=type(exc).__name__, msg=str(exc)[:200])
        raise
    finally:
        diag("invoke_done", dur_ms=int((time.time() - _started) * 1000))
