#!/usr/bin/env python3
"""Кроссплатформенная standalone-оболочка Яндекс Музыки (Qt6 / PySide6 QML).

Использует то же ядро ymusic.py и демон ymusicd по сокету, что и Plasma-плазмоид.
Запуск: python3 standalone/main.py
"""
import json
import os
import queue
import sys
import threading
import time

from PySide6.QtCore import QObject, Property, Signal, Slot, QTimer, Qt, QUrl, QPoint
from PySide6.QtGui import QColor, QGuiApplication, QIcon, QPainter, QPixmap, QPolygon
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon
from PySide6.QtQml import QQmlApplicationEngine

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPTS_DIR = os.path.join(ROOT, "contents", "scripts")
if SCRIPTS_DIR not in sys.path:
    sys.path.insert(0, SCRIPTS_DIR)

import platform_compat as pc  # noqa: E402
import ymusic  # noqa: E402

OAUTH_URL = "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d"

DEFAULT_CONFIG = {
    "yandexToken": "",
    "downloadDir": "~/Music/YandexMusic",
    "showTitle": True,
    "showCover": True,
    "showProgress": True,
    "showVolume": True,
    "autoScale": True,
    "manualScale": 100,
    "accentColor": "#fa2d48",
    "wheelApplyDelayMs": 1500,
    "sleepTimeoutMin": 40,
    "frameless": False,
    "alwaysOnTop": False,
}

MOODS = [
    {"label": "Моя волна", "station": "user:onyourwave", "color": "#fa2d48"},
    {"label": "Бодрое", "station": "mood:energetic", "color": "#ff9f0a"},
    {"label": "Весёлое", "station": "mood:happy", "color": "#ffd60a"},
    {"label": "Спокойное", "station": "mood:calm", "color": "#64d2ff"},
    {"label": "Грустное", "station": "mood:sad", "color": "#5e5ce6"},
    {"label": "Эпичное", "station": "mood:epic", "color": "#bf5af2"},
    {"label": "Рабочее", "station": "activity:work", "color": "#30d158"},
    {"label": "Тренировка", "station": "activity:workout", "color": "#ff453a"},
]


class Config(QObject):
    changed = Signal()

    def __init__(self):
        super().__init__()
        self._path = os.environ.get("YMUSIC_CONFIG_FILE") or os.path.join(pc.config_dir(), "settings.json")
        self._data = dict(DEFAULT_CONFIG)
        self._load()

    def _load(self):
        try:
            with open(self._path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                for key, default in DEFAULT_CONFIG.items():
                    if key not in data or data[key] is None:
                        continue
                    val = data[key]
                    if isinstance(default, bool):
                        self._data[key] = bool(val)
                    elif isinstance(default, int) and not isinstance(default, bool):
                        try:
                            self._data[key] = int(val)
                        except (TypeError, ValueError):
                            pass
                    elif isinstance(default, float):
                        try:
                            self._data[key] = float(val)
                        except (TypeError, ValueError):
                            pass
                    else:
                        self._data[key] = str(val)
        except Exception:
            pass

    def _set(self, key, value):
        if self._data.get(key) == value:
            return
        self._data[key] = value
        self.changed.emit()

    yandexToken = Property(str, lambda self: self._data["yandexToken"],
                           lambda self, v: self._set("yandexToken", str(v or "")), notify=changed)
    downloadDir = Property(str, lambda self: self._data["downloadDir"],
                           lambda self, v: self._set("downloadDir", str(v or "~/Music/YandexMusic")), notify=changed)
    showTitle = Property(bool, lambda self: self._data["showTitle"],
                         lambda self, v: self._set("showTitle", bool(v)), notify=changed)
    showCover = Property(bool, lambda self: self._data["showCover"],
                         lambda self, v: self._set("showCover", bool(v)), notify=changed)
    showProgress = Property(bool, lambda self: self._data["showProgress"],
                            lambda self, v: self._set("showProgress", bool(v)), notify=changed)
    showVolume = Property(bool, lambda self: self._data["showVolume"],
                          lambda self, v: self._set("showVolume", bool(v)), notify=changed)
    autoScale = Property(bool, lambda self: self._data["autoScale"],
                         lambda self, v: self._set("autoScale", bool(v)), notify=changed)
    manualScale = Property(int, lambda self: self._data["manualScale"],
                           lambda self, v: self._set("manualScale", int(v or 100)), notify=changed)
    accentColor = Property(str, lambda self: self._data["accentColor"],
                           lambda self, v: self._set("accentColor", str(v or "#fa2d48")), notify=changed)
    wheelApplyDelayMs = Property(int, lambda self: self._data["wheelApplyDelayMs"],
                                 lambda self, v: self._set("wheelApplyDelayMs", int(v or 1500)), notify=changed)
    sleepTimeoutMin = Property(int, lambda self: self._data["sleepTimeoutMin"],
                               lambda self, v: self._set("sleepTimeoutMin", int(v or 40)), notify=changed)
    frameless = Property(bool, lambda self: self._data["frameless"],
                         lambda self, v: self._set("frameless", bool(v)), notify=changed)
    alwaysOnTop = Property(bool, lambda self: self._data["alwaysOnTop"],
                           lambda self, v: self._set("alwaysOnTop", bool(v)), notify=changed)

    @Slot()
    def save(self):
        tmp = None
        try:
            os.makedirs(os.path.dirname(self._path), mode=0o700, exist_ok=True)
            tmp = f"{self._path}.{os.getpid()}.tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self._data, f, ensure_ascii=False, indent=2)
            pc.chmod_safe(tmp, 0o600)
            os.replace(tmp, self._path)
            tmp = None
        except Exception as exc:
            if tmp is not None:
                try:
                    os.unlink(tmp)
                except Exception:
                    pass
            print(f"ymusic standalone: failed to save config: {type(exc).__name__}", file=sys.stderr)


class Style(QObject):
    """Мост вместо Kirigami.Theme / Kirigami.Units."""

    highlightChanged = Signal()

    def __init__(self, config: Config):
        super().__init__()
        self._config = config
        self._config.changed.connect(self.highlightChanged.emit)
        self._grid = 18
        font = QGuiApplication.font()
        self._font_family = font.family()
        self._font_px = font.pixelSize() if font.pixelSize() > 0 else 13
        self._bg = QColor("#1e1e24")
        self._bg_alt = QColor("#2a2a32")
        self._text = QColor("#f2f2f5")

    gridUnit = Property(int, lambda self: self._grid, constant=True)
    fontFamily = Property(str, lambda self: self._font_family, constant=True)
    fontPx = Property(int, lambda self: self._font_px, constant=True)
    backgroundColor = Property(QColor, lambda self: self._bg, constant=True)
    alternateBackgroundColor = Property(QColor, lambda self: self._bg_alt, constant=True)
    textColor = Property(QColor, lambda self: self._text, constant=True)
    highlightedTextColor = Property(QColor, lambda self: self._bg, constant=True)
    config = Property(QObject, lambda self: self._config, constant=True)

    def _highlight_color(self) -> QColor:
        raw = str(self._config.accentColor or "").strip()
        c = QColor(raw)
        return c if c.isValid() else QColor("#fa2d48")

    highlightColor = Property(QColor, lambda self: self._highlight_color(), notify=highlightChanged)


class BackendBridge(QObject):
    changed = Signal()
    statusReady = Signal(object)
    settingsRequested = Signal()
    toggleWindowRequested = Signal()
    quitRequested = Signal()

    moods = Property("QVariant", lambda self: MOODS, constant=True)

    def __init__(self, config: Config):
        super().__init__()
        self.config = config
        self._state = {
            "playerActive": False,
            "hasToken": False,
            "playbackStatus": "Stopped",
            "trackTitle": "",
            "trackArtist": "",
            "trackAlbum": "",
            "artUrl": "",
            "lengthUs": 0.0,
            "positionUs": 0.0,
            "volume": 0.7,
            "prevVolume": 0.7,
            "isLiked": False,
            "isDisliked": False,
            "playMode": "sequential",
            "stationId": "",
            "eqPreset": "off",
            "eqPresets": [{"id": "off", "label": "Выключен"}],
            "eqAvailable": False,
            "eqStatusReady": False,
            "systemEqAvailable": False,
            "systemEqName": "Easy Effects",
            "systemEqHint": "",
            "statusMsg": "",
            "recentArtists": [],
            "collections": [{"id": "likes", "title": "Мне нравится", "count": 0}],
            "collectionTracks": [],
            "collectionTitle": "Мне нравится",
            "collectionDrawerOpen": False,
            "moodIndex": 0,
            "reloadSeq": 0,
        }
        self._queue: "queue.Queue[tuple[str, object]]" = queue.Queue()
        self._stop_event = threading.Event()
        self._msg_timer = QTimer(self)
        self._msg_timer.setSingleShot(True)
        self._msg_timer.setInterval(4000)
        self._msg_timer.timeout.connect(self.clearStatusMessage)
        self.statusReady.connect(self._apply_status, Qt.ConnectionType.QueuedConnection)
        self._thread = threading.Thread(target=self._worker_loop, name="ymusic-bridge", daemon=True)
        self._thread.start()

    # --- свойства, читаемые/записываемые из QML ---
    def _get(self, name, default=None):
        return self._state.get(name, default)

    def _put(self, name, value):
        if self._state.get(name) != value:
            self._state[name] = value
            self.changed.emit()

    playerActive = Property(bool, lambda self: bool(self._get("playerActive")),
                            lambda self, v: self._put("playerActive", bool(v)), notify=changed)
    hasToken = Property(bool, lambda self: bool(self._get("hasToken")),
                        lambda self, v: self._put("hasToken", bool(v)), notify=changed)
    playbackStatus = Property(str, lambda self: str(self._get("playbackStatus", "Stopped")),
                              lambda self, v: self._put("playbackStatus", str(v)), notify=changed)
    trackTitle = Property(str, lambda self: str(self._get("trackTitle", "")),
                          lambda self, v: self._put("trackTitle", str(v)), notify=changed)
    trackArtist = Property(str, lambda self: str(self._get("trackArtist", "")),
                           lambda self, v: self._put("trackArtist", str(v)), notify=changed)
    trackAlbum = Property(str, lambda self: str(self._get("trackAlbum", "")),
                          lambda self, v: self._put("trackAlbum", str(v)), notify=changed)
    artUrl = Property(str, lambda self: str(self._get("artUrl", "")),
                      lambda self, v: self._put("artUrl", str(v)), notify=changed)
    lengthUs = Property(float, lambda self: float(self._get("lengthUs", 0.0) or 0.0),
                        lambda self, v: self._put("lengthUs", float(v or 0.0)), notify=changed)
    positionUs = Property(float, lambda self: float(self._get("positionUs", 0.0) or 0.0),
                          lambda self, v: self._put("positionUs", float(v or 0.0)), notify=changed)
    volume = Property(float, lambda self: float(self._get("volume", 0.7) or 0.0),
                      lambda self, v: self._put("volume", max(0.0, min(1.0, float(v)))), notify=changed)
    prevVolume = Property(float, lambda self: float(self._get("prevVolume", 0.7) or 0.0),
                          lambda self, v: self._put("prevVolume", float(v or 0.0)), notify=changed)
    isLiked = Property(bool, lambda self: bool(self._get("isLiked")),
                       lambda self, v: self._put("isLiked", bool(v)), notify=changed)
    isDisliked = Property(bool, lambda self: bool(self._get("isDisliked")),
                          lambda self, v: self._put("isDisliked", bool(v)), notify=changed)
    playMode = Property(str, lambda self: str(self._get("playMode", "sequential")),
                        lambda self, v: self._put("playMode", str(v)), notify=changed)
    stationId = Property(str, lambda self: str(self._get("stationId", "")),
                         lambda self, v: self._put("stationId", str(v)), notify=changed)
    eqPreset = Property(str, lambda self: str(self._get("eqPreset", "off")),
                        lambda self, v: self._put("eqPreset", str(v)), notify=changed)
    eqPresets = Property("QVariant", lambda self: self._get("eqPresets", []),
                         lambda self, v: self._put("eqPresets", v), notify=changed)
    eqAvailable = Property(bool, lambda self: bool(self._get("eqAvailable")),
                           lambda self, v: self._put("eqAvailable", bool(v)), notify=changed)
    eqStatusReady = Property(bool, lambda self: bool(self._get("eqStatusReady")),
                             lambda self, v: self._put("eqStatusReady", bool(v)), notify=changed)
    systemEqAvailable = Property(bool, lambda self: bool(self._get("systemEqAvailable")),
                                 lambda self, v: self._put("systemEqAvailable", bool(v)), notify=changed)
    systemEqName = Property(str, lambda self: str(self._get("systemEqName", "Easy Effects")),
                            lambda self, v: self._put("systemEqName", str(v)), notify=changed)
    systemEqHint = Property(str, lambda self: str(self._get("systemEqHint", "")),
                            lambda self, v: self._put("systemEqHint", str(v)), notify=changed)
    statusMsg = Property(str, lambda self: str(self._get("statusMsg", "")),
                         lambda self, v: self._put("statusMsg", str(v)), notify=changed)
    recentArtists = Property("QVariant", lambda self: self._get("recentArtists", []),
                             lambda self, v: self._put("recentArtists", v), notify=changed)
    collections = Property("QVariant", lambda self: self._get("collections", []),
                           lambda self, v: self._put("collections", v), notify=changed)
    collectionTracks = Property("QVariant", lambda self: self._get("collectionTracks", []),
                                lambda self, v: self._put("collectionTracks", v), notify=changed)
    collectionTitle = Property(str, lambda self: str(self._get("collectionTitle", "Мне нравится")),
                               lambda self, v: self._put("collectionTitle", str(v)), notify=changed)
    collectionDrawerOpen = Property(bool, lambda self: bool(self._get("collectionDrawerOpen")),
                                    lambda self, v: self._put("collectionDrawerOpen", bool(v)), notify=changed)
    moodIndex = Property(int, lambda self: int(self._get("moodIndex", 0) or 0),
                         lambda self, v: self._put("moodIndex", int(v)), notify=changed)
    reloadSeq = Property(int, lambda self: int(self._get("reloadSeq", 0) or 0),
                         lambda self, v: self._put("reloadSeq", int(v)), notify=changed)

    # --- вызовы из QML ---
    @Slot(str)
    @Slot(str, "QVariant")
    def sendAction(self, action, value=None):
        if action:
            self._queue.put((str(action), value))

    @Slot(str)
    @Slot()
    def showStatusMessage(self, text=""):
        msg = str(text or "")
        self._state["statusMsg"] = msg
        if msg:
            self._msg_timer.start()
        else:
            self._msg_timer.stop()
        self.changed.emit()

    @Slot()
    def clearStatusMessage(self):
        self._msg_timer.stop()
        if self._state.get("statusMsg"):
            self._state["statusMsg"] = ""
            self.changed.emit()

    @Slot()
    def triggerStationSwitch(self):
        try:
            idx = int(self._state.get("moodIndex", 0) or 0)
            if 0 <= idx < len(MOODS):
                station = MOODS[idx].get("station")
                QTimer.singleShot(250, lambda: self._queue.put(("station", station)))
        except Exception:
            pass

    @Slot()
    def openSettings(self):
        self.settingsRequested.emit()

    @Slot()
    def openOAuth(self):
        pc.open_url(OAUTH_URL)

    @Slot("QVariant", result=str)
    def formatTime(self, us):
        try:
            total_sec = max(0, int(float(us or 0) / 1_000_000))
            return f"{total_sec // 60}:{total_sec % 60:02d}"
        except Exception:
            return "0:00"

    # --- фоновая работа с демоном ---
    def _empty_status(self, message: str) -> dict:
        token = self.config.yandexToken.strip()
        try:
            sys_eq = ymusic.system_eq_info()
        except Exception:
            sys_eq = {"available": False, "name": "Easy Effects", "installHint": ""}
        data = ymusic._base_status(
            {"station": ""},
            sys_eq,
            mode="standalone",
            active=False,
            has_token=bool(token),
            status="Stopped",
            title="",
            artist="",
            album="",
            art_url="",
            volume=0.7,
            eq_available=False,
            message=message,
        )
        data["collections"] = []
        data["recentArtists"] = []
        return data

    def _request(self, action: str, value):
        token = self.config.yandexToken.strip()
        if not token:
            return self._empty_status("Укажите OAuth-токен в настройках")
        request = {
            "token": token,
            "action": action,
            "value": value,
            "download_dir": self.config.downloadDir or "~/Music/YandexMusic",
        }
        try:
            handled, resp = ymusic.daemon_call(request, timeout=30.0 if action else 10.0)
        except Exception as exc:
            ymusic.diag("standalone_bridge_error", action=action, err=type(exc).__name__)
            return self._empty_status(f"Ошибка связи с плеером: {type(exc).__name__}")
        if resp is not None:
            return resp
        if handled and action:
            try:
                state = ymusic.load_state()
                return ymusic.build_standalone_status(
                    token, state, "Плеер не отвечает, попробуйте ещё раз", {}, allow_auto_advance=False
                )
            except Exception:
                pass
        return self._empty_status("Не удалось связаться с плеером")

    def _worker_loop(self):
        last_poll = 0.0
        while not self._stop_event.is_set():
            item = None
            try:
                item = self._queue.get(timeout=0.15)
            except queue.Empty:
                item = None
            if item is not None:
                action, value = item
                try:
                    resp = self._request(action, value)
                except Exception:
                    resp = None
                if resp is not None:
                    self.statusReady.emit(resp)
                last_poll = time.monotonic()
                continue
            now = time.monotonic()
            if now - last_poll >= 2.0:
                last_poll = now
                try:
                    resp = self._request("", None)
                except Exception:
                    resp = None
                if resp is not None:
                    self.statusReady.emit(resp)

    @Slot(object)
    def _apply_status(self, parsed):
        if not isinstance(parsed, dict):
            return
        st = self._state
        st["playerActive"] = bool(parsed.get("active"))
        st["hasToken"] = bool(parsed.get("hasToken"))
        st["playbackStatus"] = parsed.get("status") or "Stopped"
        st["trackTitle"] = parsed.get("title") or ""
        st["trackArtist"] = parsed.get("artist") or ""
        st["trackAlbum"] = parsed.get("album") or ""
        st["artUrl"] = parsed.get("artUrl") or ""
        st["lengthUs"] = float(parsed.get("lengthUs") or 0)
        st["positionUs"] = float(parsed.get("positionUs") or 0)
        if "volume" in parsed and parsed.get("volume") is not None:
            st["volume"] = max(0.0, min(1.0, float(parsed.get("volume"))))
        if "liked" in parsed:
            st["isLiked"] = bool(parsed.get("liked"))
        if "disliked" in parsed:
            st["isDisliked"] = bool(parsed.get("disliked"))
        if parsed.get("playMode"):
            st["playMode"] = str(parsed.get("playMode"))
        if "station" in parsed:
            st["stationId"] = str(parsed.get("station") or "")
        if "eqPreset" in parsed:
            st["eqPreset"] = str(parsed.get("eqPreset") or "off")
        if parsed.get("eqPresets") is not None:
            st["eqPresets"] = parsed.get("eqPresets")
        if "eqAvailable" in parsed:
            st["eqAvailable"] = bool(parsed.get("eqAvailable"))
        if "systemEqAvailable" in parsed:
            st["systemEqAvailable"] = bool(parsed.get("systemEqAvailable"))
        if "systemEqName" in parsed:
            st["systemEqName"] = str(parsed.get("systemEqName") or "Easy Effects")
        if "systemEqHint" in parsed:
            st["systemEqHint"] = str(parsed.get("systemEqHint") or "")
        if "mode" in parsed or "eqAvailable" in parsed:
            st["eqStatusReady"] = True
        if "recentArtists" in parsed and parsed.get("recentArtists") is not None:
            st["recentArtists"] = parsed.get("recentArtists")
        if "collections" in parsed and parsed.get("collections") is not None:
            st["collections"] = parsed.get("collections")
        if "collectionTracks" in parsed and parsed.get("collectionTracks") is not None:
            st["collectionTracks"] = parsed.get("collectionTracks")
            st["collectionDrawerOpen"] = not bool(parsed.get("closeCollection"))
        if parsed.get("collectionTitle"):
            st["collectionTitle"] = str(parsed.get("collectionTitle"))

        msg = parsed.get("message") or ""
        if msg:
            st["statusMsg"] = str(msg)
            self._msg_timer.start()
        if parsed.get("status") == "Playing" and str(st.get("statusMsg", "")).startswith("Пауза: таймер сна"):
            st["statusMsg"] = ""
            self._msg_timer.stop()
        self.changed.emit()

    def stop(self):
        self._stop_event.set()
        if self._thread.is_alive():
            self._thread.join(timeout=1.0)


def _create_tray_icon(app, bridge: BackendBridge):
    if not QSystemTrayIcon.isSystemTrayAvailable():
        return None
    pm = QPixmap(64, 64)
    pm.fill(Qt.GlobalColor.transparent)
    painter = QPainter(pm)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(Qt.PenStyle.NoPen)
    painter.setBrush(QColor("#fa2d48"))
    painter.drawRoundedRect(4, 4, 56, 56, 16, 16)
    painter.setBrush(QColor("#ffffff"))
    painter.drawPolygon(QPolygon([QPoint(25, 18), QPoint(25, 46), QPoint(47, 32)]))
    painter.end()

    tray = QSystemTrayIcon(QIcon(pm), app)
    tray.setToolTip("Яндекс Музыка")
    menu = QMenu()
    act_toggle = menu.addAction("Показать / Скрыть")
    act_toggle.triggered.connect(lambda checked=False: bridge.toggleWindowRequested.emit())
    act_settings = menu.addAction("Настройки")
    act_settings.triggered.connect(lambda checked=False: bridge.settingsRequested.emit())
    menu.addSeparator()
    act_quit = menu.addAction("Выход")
    act_quit.triggered.connect(lambda checked=False: bridge.quitRequested.emit())
    tray.setContextMenu(menu)
    tray.activated.connect(
        lambda reason: bridge.toggleWindowRequested.emit()
        if reason == QSystemTrayIcon.ActivationReason.Trigger else None
    )
    tray.show()
    return tray, menu


def main() -> int:
    app = QApplication(sys.argv)
    app.setApplicationName("Яндекс Музыка")
    app.setOrganizationName("com.dbulia.yandexmusic")

    config = Config()
    style = Style(config)
    bridge = BackendBridge(config)

    engine = QQmlApplicationEngine()
    engine.addImportPath(os.path.join(HERE, "qml"))
    ctx = engine.rootContext()
    ctx.setContextProperty("ym", style)
    ctx.setContextProperty("backend", bridge)
    engine.load(QUrl.fromLocalFile(os.path.join(HERE, "qml", "Main.qml")))
    if not engine.rootObjects():
        return 1

    tray_refs = _create_tray_icon(app, bridge)
    _ = tray_refs  # держим ссылки живыми до выхода из main

    if not config.yandexToken.strip():
        QTimer.singleShot(500, bridge.settingsRequested.emit)

    smoke = os.environ.get("YMUSIC_SMOKE_TEST")
    if smoke:
        QTimer.singleShot(int(os.environ.get("YMUSIC_SMOKE_TEST_MS", "2000")), app.quit)

    app.aboutToQuit.connect(bridge.stop)
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
