import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Window

import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami

Item {
    id: fullRep

    required property var rootItem
    property int reloadSeq: 0
    property string activeStationId: "user:onyourwave"
    readonly property string drawerTitle: fullRep.rootItem.collectionTitle || "Мне нравится"
    property int waveMenuTab: 0
    property double lastPrevClickMs: 0
    property real wavePopupAnchorX: 0
    property real wavePopupAnchorW: 0
    property var waveChipBtnRef: null
    property var moodChipBtnRef: null
    property var collectionChipBtnRef: null
    readonly property var waveChipBtn: waveChipBtnRef
    readonly property var moodChipBtn: moodChipBtnRef
    readonly property var collectionChipBtn: collectionChipBtnRef
    property bool modePopupFromWheel: false

    readonly property int wheelApplyDelayMs: Math.max(300, Plasmoid.configuration.wheelApplyDelayMs ?? 1500)
    readonly property int sleepTimeoutMin: Math.max(1, Plasmoid.configuration.sleepTimeoutMin ?? 40)

    property int wheelWaveIndex: -1
    property int wheelMoodIndex: -1
    property int wheelCollectionIndex: -1
    property int wheelModeIndex: -1

    function noteInteraction() {
        sleepInactivityTimer.restart();
    }

    // Ширина поповеров подбирается по самой широкой строке меню (с отступами),
    // но не выходит за пределы экрана. Шрифты и вертикальный ритм — от uiScale,
    // как у остальных элементов плазмоида.
    readonly property real popupScale: Math.max(1.0, fullRep.uiScale)
    readonly property real popupMargin: Math.round(10 * fullRep.popupScale)

    // Единая типографика плазмоида: один системный шрифт и фиксированная шкала.
    readonly property string fontFamily: Kirigami.Theme.defaultFont.family
    readonly property int baseFontPx: Kirigami.Theme.defaultFont.pixelSize
    readonly property int fontDisplayPx: Math.max(14, Math.round(baseFontPx * 1.22 * fullRep.uiScale))
    readonly property int fontTitlePx: Math.max(11, Math.round(baseFontPx * 1.05 * fullRep.uiScale))
    readonly property int fontBodyPx: Math.max(10, Math.round(baseFontPx * 0.95 * fullRep.uiScale))
    readonly property int fontCalloutPx: Math.max(9, Math.round(baseFontPx * 0.87 * fullRep.uiScale))
    readonly property int fontCaptionPx: Math.max(8, Math.round(baseFontPx * 0.8 * fullRep.uiScale))
    readonly property int fontMicroPx: Math.max(8, Math.round(baseFontPx * 0.72 * fullRep.uiScale))
    readonly property int menuFontPx: fontBodyPx
    readonly property int menuSmallFontPx: fontCaptionPx
    readonly property int menuTitleFontPx: fontTitlePx
    readonly property real menuRowPad: Math.round(7 * fullRep.uiScale)
    readonly property real menuGap: Math.round(7 * fullRep.uiScale)
    readonly property real menuDotW: Math.round(9 * fullRep.uiScale)
    readonly property real menuIconW: Math.round(Kirigami.Units.gridUnit * 0.9 * fullRep.uiScale)
    readonly property real menuCheckW: Math.round(Kirigami.Units.gridUnit * 0.8 * fullRep.uiScale)
    readonly property real menuToolW: Math.round(Kirigami.Units.gridUnit * 1.5 * fullRep.uiScale)
    readonly property real menuCoverW: Math.round(Kirigami.Units.gridUnit * 2 * fullRep.uiScale)

    FontMetrics {
        id: menuMetrics
        font.family: fullRep.fontFamily
        font.pixelSize: fullRep.menuFontPx
    }
    FontMetrics {
        id: menuSmallMetrics
        font.family: fullRep.fontFamily
        font.pixelSize: fullRep.menuSmallFontPx
    }
    FontMetrics {
        id: menuTitleMetrics
        font.family: fullRep.fontFamily
        font.pixelSize: fullRep.menuTitleFontPx
    }

    function menuTextWidth(text, metrics) {
        var m = metrics || menuMetrics;
        var s = (text === undefined || text === null) ? "" : String(text);
        return Math.ceil(m.advanceWidth(s)) + Math.ceil(4 * fullRep.uiScale);
    }

    function modeMenuWidth() {
        var labels = ["Поочерёдно", "По кругу", "Вперемешку"];
        var best = 0;
        for (var i = 0; i < labels.length; ++i)
            best = Math.max(best, fullRep.menuTextWidth(labels[i]));
        var pad = Math.round(7 * fullRep.uiScale);
        return best + fullRep.menuGap + fullRep.menuCheckW + 2 * fullRep.menuRowPad + 2 * pad;
    }

    function waveMenuWidth() {
        var pad = Math.round(10 * fullRep.uiScale);
        var gap = fullRep.menuGap;
        var rowPad = fullRep.menuRowPad;
        var title = fullRep.waveMenuTab === 0 ? "Волны" : (fullRep.waveMenuTab === 1 ? "Настроение" : "Коллекция");
        var headerW = fullRep.menuTextWidth(title, menuTitleMetrics);
        if (fullRep.waveMenuTab === 2 && fullRep.rootItem.hasToken)
            headerW += Math.round(6 * fullRep.uiScale) + Math.round(Kirigami.Units.gridUnit * 1.6 * fullRep.uiScale);
        var best = headerW;
        if (fullRep.waveMenuTab === 0) {
            var waves = fullRep.baseWaves || [];
            for (var i = 0; i < waves.length; ++i) {
                best = Math.max(best, fullRep.menuDotW + gap + fullRep.menuTextWidth(waves[i].title) + gap + fullRep.menuCheckW);
            }
            var artists = fullRep.rootItem.recentArtists || [];
            for (var j = 0; j < artists.length; ++j) {
                if (!artists[j].name) continue;
                var artistLabel = artists[j].name + " · В стиле артиста";
                best = Math.max(best, fullRep.menuDotW + gap + fullRep.menuTextWidth(artistLabel) + gap + fullRep.menuCheckW);
            }
        } else if (fullRep.waveMenuTab === 1) {
            var moods = fullRep.rootItem.moods || [];
            for (var m = 0; m < moods.length; ++m)
                best = Math.max(best, fullRep.menuDotW + gap + fullRep.menuTextWidth(moods[m].label) + gap + fullRep.menuCheckW);
        } else {
            var cols = fullRep.rootItem.collections || [{ id: "likes", title: "Мне нравится", count: 0 }];
            var colGap = Math.round(6 * fullRep.uiScale);
            for (var c = 0; c < cols.length; ++c) {
                var col = cols[c];
                var label = col.count > 0 ? (col.title + " (" + col.count + ")") : col.title;
                var rowW = fullRep.menuIconW + colGap + fullRep.menuTextWidth(label) + colGap + fullRep.menuCheckW;
                if (col.id !== "likes" && fullRep.rootItem.hasToken)
                    rowW += 2 * (colGap + fullRep.menuToolW);
                best = Math.max(best, rowW);
            }
        }
        return best + 2 * rowPad + 2 * pad;
    }

    function playlistDialogWidth() {
        var pad = Math.round(12 * fullRep.uiScale);
        var title = playlistDialog.editMode === "create" ? "Новый плейлист"
            : (playlistDialog.editMode === "rename" ? "Переименовать плейлист" : "Удалить плейлист?");
        var accept = playlistDialog.editMode === "create" ? "Создать"
            : (playlistDialog.editMode === "rename" ? "Сохранить" : "Удалить");
        var best = fullRep.menuTextWidth(title, menuTitleMetrics);
        if (playlistDialog.editMode === "delete") {
            var msg = "«" + playlistDialog.editTitle + "» — это действие нельзя отменить.";
            var msgW = fullRep.menuTextWidth(msg);
            var wrapMax = Math.round(Kirigami.Units.gridUnit * 18 * fullRep.uiScale);
            best = Math.max(best, Math.min(msgW, wrapMax));
        } else {
            best = Math.max(best, fullRep.menuTextWidth("Название плейлиста") + Math.round(24 * fullRep.uiScale));
        }
        var buttonsW = fullRep.menuTextWidth("Отмена") + fullRep.menuTextWidth(accept)
            + Math.round(Kirigami.Units.gridUnit * 3.2 * fullRep.uiScale)
            + Math.round(6 * fullRep.uiScale);
        best = Math.max(best, buttonsW);
        return best + 2 * pad;
    }

    function collectionMenuWidth() {
        var pad = Math.round(12 * fullRep.uiScale);
        var gap = fullRep.menuGap;
        var tracks = fullRep.rootItem.collectionTracks || [];
        var titleW = Math.max(fullRep.menuTextWidth(fullRep.drawerTitle, menuTitleMetrics),
                              fullRep.menuTextWidth(tracks.length + " треков", menuSmallMetrics));
        var headerW = titleW;
        if (tracks.length > 0)
            headerW += gap + fullRep.menuTextWidth("Слушать") + Math.round(Kirigami.Units.gridUnit * 2.6 * fullRep.uiScale);
        if (fullRep.managingUserPlaylist && fullRep.rootItem.hasToken)
            headerW += gap + Math.round(Kirigami.Units.gridUnit * 1.8 * fullRep.uiScale);
        headerW += gap + Math.round(Kirigami.Units.gridUnit * 1.8 * fullRep.uiScale);
        var best = headerW;
        var trackPad = Math.round(8 * fullRep.uiScale);
        for (var i = 0; i < tracks.length; ++i) {
            var t = tracks[i] || {};
            var textW = Math.max(fullRep.menuTextWidth(t.title || "Без названия"),
                                 fullRep.menuTextWidth(t.artist || "", menuSmallMetrics));
            var rowW = fullRep.menuCoverW + gap + textW + gap
                + fullRep.menuTextWidth(fullRep.rootItem.formatTime((t.durationMs || 0) * 1000), menuSmallMetrics);
            if (fullRep.managingUserPlaylist && fullRep.rootItem.hasToken)
                rowW += gap + Math.round(Kirigami.Units.gridUnit * 1.3 * fullRep.uiScale);
            rowW += 2 * trackPad;
            best = Math.max(best, rowW);
        }
        if (tracks.length === 0) {
            var empty = fullRep.rootItem.hasToken
                ? "Список пуст"
                : "Для загрузки «Мне нравится» и плейлистов укажите OAuth-токен в настройках (⚙)";
            best = Math.max(best, Math.min(fullRep.menuTextWidth(empty), Math.round(Kirigami.Units.gridUnit * 18 * fullRep.uiScale)));
        }
        return best + 2 * pad;
    }

    function popupScreenGeometry(item, lx, ly) {
        var p = item.mapToGlobal(Qt.point(lx, ly));
        var screens = Qt.application.screens || [];
        var best = null;
        var bestDist = Infinity;
        for (var i = 0; i < screens.length; ++i) {
            var s = screens[i];
            // Qt 6: Screen objects expose virtualX/virtualY/width/height;
            // Qt 5: geometry / desktopAvailableGeometry.
            var g = s.virtualX !== undefined
                ? Qt.rect(s.virtualX, s.virtualY, s.width, s.height)
                : (s.geometry || s.desktopAvailableGeometry);
            if (!g || g.width <= 0 || g.height <= 0) continue;
            if (p.x >= g.x && p.y >= g.y && p.x <= g.x + g.width && p.y <= g.y + g.height)
                return g;
            var dx = p.x - (g.x + g.width / 2);
            var dy = p.y - (g.y + g.height / 2);
            var dist = dx * dx + dy * dy;
            if (dist < bestDist) {
                bestDist = dist;
                best = g;
            }
        }
        if (best) return best;
        var att = Screen.geometry || Screen.desktopAvailableGeometry;
        if (att && att.width > 0) return att;
        var win = fullRep.Window.window;
        return win ? Qt.rect(0, 0, win.width, win.height) : Qt.rect(0, 0, 1920, 1080);
    }

    function popupFitWidth(item, desired) {
        var g = fullRep.popupScreenGeometry(item, 0, 0);
        var screenLimit = g.width - 2 * fullRep.popupMargin;
        // Ширина по содержимому; ограничиваем только экраном.
        return Math.max(1, Math.min(Math.ceil(desired), screenLimit));
    }

    function popupClampLocal(item, lx, ly, w, h) {
        var g = fullRep.popupScreenGeometry(item, lx, ly);
        var p = item.mapToGlobal(Qt.point(lx, ly));
        var minX = g.x + fullRep.popupMargin;
        var minY = g.y + fullRep.popupMargin;
        var maxX = Math.max(minX, g.x + g.width - w - fullRep.popupMargin);
        var maxY = Math.max(minY, g.y + g.height - h - fullRep.popupMargin);
        return item.mapFromGlobal(Qt.point(
            Math.max(minX, Math.min(p.x, maxX)),
            Math.max(minY, Math.min(p.y, maxY))
        ));
    }

    // lyPreferred / lyAlternate — локальные Y для двух вариантов открытия
    // (над якорем и под ним). Выбирается тот, который требует меньше сдвига.
    function popupFittedPos(item, lx, lyPreferred, lyAlternate, w, h) {
        var g = fullRep.popupScreenGeometry(item, lx, lyPreferred);
        var minX = g.x + fullRep.popupMargin;
        var minY = g.y + fullRep.popupMargin;
        var maxX = Math.max(minX, g.x + g.width - w - fullRep.popupMargin);
        var maxY = Math.max(minY, g.y + g.height - h - fullRep.popupMargin);

        var pp = item.mapToGlobal(Qt.point(lx, lyPreferred));
        var pa = item.mapToGlobal(Qt.point(lx, lyAlternate));
        var cp = Qt.point(Math.max(minX, Math.min(pp.x, maxX)), Math.max(minY, Math.min(pp.y, maxY)));
        var ca = Qt.point(Math.max(minX, Math.min(pa.x, maxX)), Math.max(minY, Math.min(pa.y, maxY)));
        var shiftP = Math.abs(cp.x - pp.x) + Math.abs(cp.y - pp.y);
        var shiftA = Math.abs(ca.x - pa.x) + Math.abs(ca.y - pa.y);
        var chosen = shiftP <= shiftA ? cp : ca;
        return item.mapFromGlobal(chosen);
    }

    property real pendingVolume: -1
    property double volumeUiBaseTs: 0
    property real volumeUiFrom: 0
    property real volumeUiTo: 0

    function setVolumeSmooth(target) {
        var v = Math.max(0, Math.min(1, target));
        fullRep.volumeUiFrom = fullRep.rootItem.volume;
        fullRep.volumeUiTo = v;
        fullRep.volumeUiBaseTs = Date.now();
        volumeAnim.stop();
        volumeAnim.from = fullRep.volumeUiFrom;
        volumeAnim.to = fullRep.volumeUiTo;
        volumeAnim.start();
        fullRep.pendingVolume = v;
        volumeCommitTimer.restart();
    }

    NumberAnimation {
        id: volumeAnim
        target: fullRep.rootItem
        property: "volume"
        duration: 120
        easing.type: Easing.OutCubic
    }

    Timer {
        id: volumeCommitTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (fullRep.pendingVolume < 0) return;
            fullRep.rootItem.sendAction("volume", fullRep.pendingVolume.toFixed(2));
            fullRep.pendingVolume = -1;
        }
    }

    HoverHandler {
        id: rootHover
        onHoveredChanged: if (hovered) fullRep.noteInteraction()
    }

    function listFromWaves() {
        var arr = [];
        for (var i = 0; i < fullRep.baseWaves.length; i++) {
            arr.push({
                title: fullRep.baseWaves[i].title,
                station: fullRep.baseWaves[i].station,
                color: fullRep.baseWaves[i].color,
                isArtist: false
            });
        }
        var artists = fullRep.rootItem.recentArtists || [];
        for (var j = 0; j < artists.length; j++) {
            if (artists[j].name) {
                arr.push({
                    title: artists[j].name,
                    station: "__in_style__:" + artists[j].name,
                    color: "#bf5af2",
                    isArtist: true
                });
            }
        }
        return arr;
    }

    function currentWaveListIndex() {
        var list = listFromWaves();
        for (var i = 0; i < list.length; i++) {
            if (list[i].station === fullRep.activeStationId) return i;
        }
        return 0;
    }

    function currentCollectionIndex() {
        var cols = fullRep.rootItem.collections || [];
        for (var i = 0; i < cols.length; i++) {
            if ("collection:" + cols[i].id === fullRep.activeStationId) return i;
        }
        return 0;
    }

    function openWaveMenu(tab, anchorItem) {
        var row = chipRow;
        var p = anchorItem ? anchorItem.mapToItem(row, 0, 0) : {x: 0};
        fullRep.wavePopupAnchorX = p.x;
        fullRep.wavePopupAnchorW = anchorItem ? anchorItem.width : 0;
        fullRep.waveMenuTab = tab;
        if (!wavePopup.opened) wavePopup.open();
    }

    property real wheelSelectAccum: 0

    function wheelStep(deltaY) {
        // Один щелчок колеса мыши (|angleDelta| >= 100) — ровно один пункт.
        if (Math.abs(deltaY) >= 100) {
            fullRep.wheelSelectAccum = 0;
            return deltaY > 0 ? -1 : 1;
        }
        // Тачпад/плавная прокрутка: накапливаем до одного щелчка.
        fullRep.wheelSelectAccum += deltaY;
        if (Math.abs(fullRep.wheelSelectAccum) >= 90) {
            var dir = fullRep.wheelSelectAccum > 0 ? -1 : 1;
            fullRep.wheelSelectAccum = 0;
            return dir;
        }
        return 0;
    }

    function wheelSelectWave(deltaY) {
        var list = listFromWaves();
        if (list.length === 0) return;
        var step = wheelStep(deltaY);
        if (step === 0) return;
        noteInteraction();
        if (fullRep.wheelWaveIndex < 0) fullRep.wheelWaveIndex = currentWaveListIndex();
        fullRep.wheelWaveIndex = (fullRep.wheelWaveIndex + step + list.length) % list.length;
        openWaveMenu(0, waveChipBtn);
        waveApplyTimer.restart();
    }

    function wheelSelectMood(deltaY) {
        var moods = fullRep.rootItem.moods || [];
        if (moods.length === 0) return;
        var step = wheelStep(deltaY);
        if (step === 0) return;
        noteInteraction();
        if (fullRep.wheelMoodIndex < 0) fullRep.wheelMoodIndex = fullRep.rootItem.moodIndex;
        fullRep.wheelMoodIndex = (fullRep.wheelMoodIndex + step + moods.length) % moods.length;
        openWaveMenu(1, moodChipBtn);
        moodApplyTimer.restart();
    }

    function wheelSelectCollection(deltaY) {
        var cols = fullRep.rootItem.collections || [];
        if (cols.length === 0) return;
        var step = wheelStep(deltaY);
        if (step === 0) return;
        noteInteraction();
        if (fullRep.wheelCollectionIndex < 0) fullRep.wheelCollectionIndex = currentCollectionIndex();
        fullRep.wheelCollectionIndex = (fullRep.wheelCollectionIndex + step + cols.length) % cols.length;
        openWaveMenu(2, collectionChipBtn);
        collectionApplyTimer.restart();
    }

    function wheelSelectMode(deltaY) {
        var order = ["sequential", "loop", "shuffle"];
        var step = wheelStep(deltaY);
        if (step === 0) return;
        noteInteraction();
        if (fullRep.wheelModeIndex < 0) {
            var idx = order.indexOf(fullRep.rootItem.playMode);
            fullRep.wheelModeIndex = idx >= 0 ? idx : 0;
        }
        fullRep.wheelModeIndex = (fullRep.wheelModeIndex + step + order.length) % order.length;
        fullRep.modePopupFromWheel = true;
        if (!modePopup.opened) modePopup.open();
        modeApplyTimer.restart();
    }

    function applyWheelWave() {
        var list = listFromWaves();
        if (fullRep.wheelWaveIndex < 0 || fullRep.wheelWaveIndex >= list.length) return;
        var item = list[fullRep.wheelWaveIndex];
        fullRep.activeStationId = item.station;
        if (item.isArtist) {
            fullRep.rootItem.sendAction("in_style", fullRep.playlistArg(item.title));
        } else {
            fullRep.rootItem.sendAction("station", item.station);
        }
        wavePopup.close();
        fullRep.wheelWaveIndex = -1;
    }

    function applyWheelMood() {
        var moods = fullRep.rootItem.moods || [];
        if (fullRep.wheelMoodIndex < 0 || fullRep.wheelMoodIndex >= moods.length) return;
        var item = moods[fullRep.wheelMoodIndex];
        fullRep.activeStationId = item.station;
        fullRep.rootItem.moodIndex = fullRep.wheelMoodIndex;
        fullRep.rootItem.triggerStationSwitch();
        wavePopup.close();
        fullRep.wheelMoodIndex = -1;
    }

    function applyWheelCollection() {
        var cols = fullRep.rootItem.collections || [];
        if (fullRep.wheelCollectionIndex < 0 || fullRep.wheelCollectionIndex >= cols.length) return;
        var item = cols[fullRep.wheelCollectionIndex];
        fullRep.rootItem.collectionTitle = item.title;
        fullRep.activeStationId = "collection:" + item.id;
        fullRep.rootItem.sendAction("collection", item.id);
        wavePopup.close();
        fullRep.wheelCollectionIndex = -1;
    }

    function ensureVisible(view, idx) {
        if (!view || idx < 0) return;
        if (idx < view.indexAt(1, view.contentY + 1) || idx > view.indexAt(1, view.contentY + view.height - 1)) {
            view.positionViewAtIndex(idx, ListView.Contain);
        }
    }

    Connections {
        target: fullRep.rootItem
        function onStationIdChanged() {
            if (fullRep.rootItem.stationId && fullRep.rootItem.stationId !== fullRep.activeStationId)
                fullRep.activeStationId = fullRep.rootItem.stationId;
        }
    }

    Component.onCompleted: {
        if (fullRep.rootItem.stationId)
            fullRep.activeStationId = fullRep.rootItem.stationId;
    }

    Connections {
        target: fullRep
        function onWheelWaveIndexChanged() {
            if (fullRep.waveMenuTab === 0 && waveListView)
                fullRep.ensureVisible(waveListView, fullRep.wheelWaveIndex);
        }
        function onWheelMoodIndexChanged() {
            if (fullRep.waveMenuTab === 1 && moodListView)
                fullRep.ensureVisible(moodListView, fullRep.wheelMoodIndex);
        }
        function onWheelCollectionIndexChanged() {
            if (fullRep.waveMenuTab === 2 && collectionListView)
                fullRep.ensureVisible(collectionListView, fullRep.wheelCollectionIndex);
        }
    }

    function applyWheelMode() {
        var order = ["sequential", "loop", "shuffle"];
        if (fullRep.wheelModeIndex < 0 || fullRep.wheelModeIndex >= order.length) return;
        fullRep.rootItem.playMode = order[fullRep.wheelModeIndex];
        fullRep.rootItem.sendAction("cycle_mode_to", order[fullRep.wheelModeIndex]);
        fullRep.wheelModeIndex = -1;
        fullRep.modePopupFromWheel = false;
        modePopup.close();
    }

    Layout.minimumWidth: Kirigami.Units.gridUnit * 16
    Layout.minimumHeight: Kirigami.Units.gridUnit * 4.5
    Layout.preferredWidth: Kirigami.Units.gridUnit * 38
    Layout.preferredHeight: Kirigami.Units.gridUnit * 6.2

    readonly property bool autoScale: Plasmoid.configuration.autoScale ?? true
    readonly property real uiScale: autoScale
        ? Math.max(0.75, Math.min(2.0, width / (Kirigami.Units.gridUnit * 40)))
        : Math.max(0.6, Math.min(2.2, (Plasmoid.configuration.manualScale ?? 100) / 100.0))

    readonly property color accent: {
        var raw = String(Plasmoid.configuration.accentColor || "").trim();
        if (/^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(raw)) {
            return raw;
        }
        return Kirigami.Theme.highlightColor;
    }
    readonly property color menuBg: Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, 0.96)
    readonly property color menuBgAlt: Qt.rgba(Kirigami.Theme.alternateBackgroundColor.r, Kirigami.Theme.alternateBackgroundColor.g, Kirigami.Theme.alternateBackgroundColor.b, 0.92)
    readonly property color menuText: Kirigami.Theme.textColor
    readonly property color menuSubText: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.56)
    readonly property color menuHighlight: Kirigami.Theme.highlightColor
    readonly property color menuHighlightText: Kirigami.Theme.highlightedTextColor
    readonly property color menuBorder: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.10)
    readonly property color menuSeparator: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
    readonly property color menuHover: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
    readonly property color menuActive: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.14)
    readonly property int menuRadius: Math.round(16 * fullRep.uiScale)
    readonly property bool managingUserPlaylist: fullRep.activeStationId.indexOf("collection:") === 0
        && fullRep.activeStationId !== "collection:likes"
    readonly property bool showCover: Plasmoid.configuration.showCover ?? true
    readonly property bool showProgress: Plasmoid.configuration.showProgress ?? true
    readonly property bool showVolume: Plasmoid.configuration.showVolume ?? true
    readonly property bool showTitle: Plasmoid.configuration.showTitle ?? true

    readonly property var baseWaves: [
        { title: "Моя волна", station: "user:onyourwave", color: "#fa2d48" },
        { title: "Время растрогаться", station: "mood:sad", color: "#bf5af2" },
        { title: "Хочется инди", station: "genre:indie", color: "#0a84ff" },
        { title: "Русское инди", station: "genre:rusindie", color: "#5e5ce6" },
        { title: "Весь этот джаз", station: "genre:jazz", color: "#ff375f" },
        { title: "Рок", station: "genre:rock", color: "#ff453a" },
        { title: "Электроника", station: "genre:electronics", color: "#64d2ff" },
        { title: "Хип-хоп", station: "genre:rap", color: "#ff9f0a" },
        { title: "Метал", station: "genre:metal", color: "#98989d" },
        { title: "Лоу-фай", station: "genre:lofi", color: "#30d158" },
        { title: "Танцевальная", station: "genre:dance", color: "#ffd60a" },
        { title: "Поп", station: "genre:pop", color: "#ff375f" }
    ]

    function openPlaylistDialog(mode, kind, currentTitle) {
        playlistDialog.editMode = mode || "create";
        playlistDialog.editKind = kind || "";
        playlistDialog.editTitle = currentTitle || "";
        playlistDialog.open();
    }

    function playlistArg(text) {
        return "\"" + String(text || "").replace(/["\\]/g, "").replace(/[\r\n]+/g, " ").trim() + "\"";
    }

    function togglePlayPause() {
        if (fullRep.rootItem.playbackStatus === "Playing") {
            fullRep.rootItem.sendAction("pause");
        } else {
            if (fullRep.rootItem.statusMsg.indexOf("таймер сна") === 0) {
                fullRep.rootItem.clearStatusMessage();
            }
            fullRep.rootItem.sendAction("play");
        }
    }

    function handlePrevClick() {
        var now = Date.now();
        if (now - fullRep.lastPrevClickMs <= 450) {
            fullRep.lastPrevClickMs = 0;
            fullRep.rootItem.sendAction("previous");
        } else {
            fullRep.lastPrevClickMs = now;
            fullRep.rootItem.positionUs = 0;
            fullRep.rootItem.sendAction("seek", 0);
        }
    }

    function cyclePlayMode() {
        var order = ["sequential", "loop", "shuffle"];
        var idx = order.indexOf(fullRep.rootItem.playMode);
        fullRep.rootItem.playMode = order[(idx + 1) % order.length];
        fullRep.rootItem.sendAction("cycle_mode");
    }

    function toggleMute() {
        if (fullRep.rootItem.volume > 0.01) {
            fullRep.rootItem.prevVolume = fullRep.rootItem.volume;
            fullRep.rootItem.volume = 0;
            fullRep.rootItem.sendAction("volume", "0.00");
        } else {
            var restored = fullRep.rootItem.prevVolume > 0.05 ? fullRep.rootItem.prevVolume : 0.75;
            fullRep.rootItem.volume = restored;
            fullRep.rootItem.sendAction("volume", restored.toFixed(2));
        }
    }

    function showVolumePopupFromWheel() {
        volCloseTimer.interval = fullRep.wheelApplyDelayMs;
        if (!volPopup.opened) volPopup.open();
        volCloseTimer.restart();
    }

    function updateVolumePopupState() {
        if (volBtnHover.hovered || volPopupHover.hovered || volDragMouse.pressed) {
            volCloseTimer.stop();
            if (!volPopup.opened) {
                volPopup.open();
            }
        } else {
            // Не перебиваем длинную задержку после колесика коротким hover-таймером.
            if (volCloseTimer.interval < 250) volCloseTimer.interval = 250;
            volCloseTimer.restart();
        }
    }

    function toggleEqPopup() {
        if (eqPopup.opened) {
            eqPopup.close();
        } else {
            eqPopup.open();
        }
    }

    // Timers for wheel selection (apply after pause)
    Timer {
        id: sleepInactivityTimer
        interval: Math.max(1, fullRep.sleepTimeoutMin) * 60 * 1000
        repeat: false
        running: fullRep.rootItem.playbackStatus === "Playing"
        onTriggered: {
            if (fullRep.rootItem.playbackStatus === "Playing") {
                fullRep.rootItem.showStatusMessage("Пауза: таймер сна (" + fullRep.sleepTimeoutMin + " мин)");
                fullRep.rootItem.sendAction("pause");
            }
        }
    }

    // Удерживание курсора над виджетом тоже считается активностью.
    Timer {
        interval: 5000
        repeat: true
        running: rootHover.hovered && fullRep.rootItem.playbackStatus === "Playing"
        onTriggered: fullRep.noteInteraction()
    }

    Timer {
        id: waveApplyTimer
        interval: fullRep.wheelApplyDelayMs
        repeat: false
        onTriggered: fullRep.applyWheelWave()
    }
    Timer {
        id: moodApplyTimer
        interval: fullRep.wheelApplyDelayMs
        repeat: false
        onTriggered: fullRep.applyWheelMood()
    }
    Timer {
        id: collectionApplyTimer
        interval: fullRep.wheelApplyDelayMs
        repeat: false
        onTriggered: fullRep.applyWheelCollection()
    }
    Timer {
        id: modeApplyTimer
        interval: fullRep.wheelApplyDelayMs
        repeat: false
        onTriggered: fullRep.applyWheelMode()
    }

    Timer {
        id: volCloseTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!volBtnHover.hovered && !volPopupHover.hovered && !volDragMouse.pressed) {
                volPopup.close();
            }
            // Возвращаем короткую задержку для обычного hover-поведения.
            volCloseTimer.interval = 180;
        }
    }

    // Centered Horizontal Pill Frame (always keeps sleek Minimalist Strip+ proportions)
    Item {
        id: pillFrame
        width: parent.width
        height: Math.min(parent.height, Math.round(Kirigami.Units.gridUnit * 6.4 * fullRep.uiScale))
        anchors.centerIn: parent

        // Колёсико по всему виджету: громкость по умолчанию; на кнопках выбора — переключение пунктов.
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                // Меню выбора колёсиком должно оставаться открытым и переключаться дальше;
                // блокируем только посторонние popup/диалоги.
                if (collectionPopup.opened || playlistDialog.opened) return;
                if (waveChipBtn.hovered) {
                    fullRep.wheelSelectWave(event.angleDelta.y);
                    return;
                }
                if (moodChipBtn.hovered) {
                    fullRep.wheelSelectMood(event.angleDelta.y);
                    return;
                }
                if (collectionChipBtn.hovered) {
                    fullRep.wheelSelectCollection(event.angleDelta.y);
                    return;
                }
                if (modeBtn.hovered) {
                    fullRep.wheelSelectMode(event.angleDelta.y);
                    return;
                }
                // В любой другой точке плазмоида — громкость.
                fullRep.noteInteraction();
                var dy = event.pixelDelta && event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y;
                if (dy === 0) return;
                // Плавнее: небольшой шаг + анимация, а в backend шлём не чаще чем раз в 120мс.
                var step = Math.max(-0.08, Math.min(0.08, dy / 1200));
                if (Math.abs(step) < 0.01) step = dy > 0 ? 0.01 : -0.01;
                var base = (volumeAnim.running ? fullRep.volumeUiTo : fullRep.rootItem.volume);
                fullRep.setVolumeSmooth(base + step);
                fullRep.showVolumePopupFromWheel();
            }
        }

    // Media Pill Frosted Glass Backdrop
    Rectangle {
        anchors.fill: parent
        radius: Math.round(22 * fullRep.uiScale)
        clip: true
        border.width: 1
        border.color: "#2cffffff"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#ee242429" }
            GradientStop { position: 0.45; color: "#ec1d1f26" }
            GradientStop { position: 1.0; color: "#f016181e" }
        }

        // Subtle ambient color wash behind album cover on the left
        Canvas {
            anchors.fill: parent
            property color tintColor: fullRep.accent
            onTintColorChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                var cx = Math.min(width * 0.14, height * 0.72);
                var cy = height * 0.5;
                var r = Math.max(height * 1.25, width * 0.26);
                var g = ctx.createRadialGradient(cx, cy, 4, cx, cy, r);
                g.addColorStop(0.0, Qt.rgba(tintColor.r, tintColor.g, tintColor.b, 0.24));
                g.addColorStop(0.5, Qt.rgba(tintColor.r, tintColor.g, tintColor.b, 0.06));
                g.addColorStop(1.0, "rgba(0,0,0,0)");
                ctx.fillStyle = g;
                ctx.fillRect(0, 0, width, height);
            }
        }
    }

    // Main Horizontal Pill Layout
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Math.round(14 * fullRep.uiScale)
        anchors.rightMargin: Math.round(14 * fullRep.uiScale)
        anchors.topMargin: Math.round(10 * fullRep.uiScale)
        anchors.bottomMargin: Math.round(10 * fullRep.uiScale)
        spacing: Math.round(14 * fullRep.uiScale)

        // 1. Left: Rounded-Square Cover Art
        Item {
            visible: fullRep.showCover
            readonly property real coverSz: Math.round(Math.min(pillFrame.height - 20 * fullRep.uiScale, Kirigami.Units.gridUnit * 4.4 * fullRep.uiScale))
            Layout.preferredWidth: Math.max(36, coverSz)
            Layout.preferredHeight: Math.max(36, coverSz)
            Layout.alignment: Qt.AlignVCenter

            Rectangle {
                anchors.fill: parent
                radius: Math.round(12 * fullRep.uiScale)
                color: "#22ffffff"
                border.width: 1
                border.color: "#2effffff"
                clip: true

                Image {
                    id: coverImg
                    anchors.fill: parent
                    source: fullRep.rootItem.artUrl
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                }

                Kirigami.Icon {
                    anchors.centerIn: parent
                    width: parent.width * 0.52
                    height: parent.height * 0.52
                    source: "media-album-cover"
                    color: "#ffffff"
                    visible: coverImg.status !== Image.Ready
                    opacity: 0.72
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (fullRep.rootItem.playerActive) fullRep.rootItem.sendAction("raise");
                        else fullRep.rootItem.sendAction("open");
                    }
                }
            }
        }

        // 2. Middle-Left: Track Title, Artist, Scrubber & Time
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: Math.round(Kirigami.Units.gridUnit * 4 * fullRep.uiScale)
            Layout.alignment: Qt.AlignVCenter
            spacing: Math.max(2, Math.round(3 * fullRep.uiScale))

            QQC2.Label {
                Layout.fillWidth: true
                text: fullRep.rootItem.playerActive
                    ? (fullRep.rootItem.trackTitle || "Яндекс Музыка")
                    : (fullRep.rootItem.trackTitle || "Автономный режим")
                color: "#ffffff"
                font.family: fullRep.fontFamily
                font.weight: Font.Bold
                font.pixelSize: fullRep.fontDisplayPx
                elide: Text.ElideRight
            }

            QQC2.Label {
                Layout.fillWidth: true
                text: fullRep.rootItem.playerActive
                    ? (fullRep.rootItem.trackArtist || "Нажмите ▶ или выберите волну")
                    : "Укажите OAuth-токен в настройках"
                color: "#a6a6ae"
                font.family: fullRep.fontFamily
                font.weight: Font.Medium
                font.pixelSize: fullRep.fontBodyPx
                elide: Text.ElideRight
            }

            // Sleek Scrubber
            Item {
                id: scrubberWrap
                Layout.fillWidth: true
                Layout.topMargin: Math.round(2 * fullRep.uiScale)
                visible: fullRep.showProgress && fullRep.rootItem.playerActive && fullRep.rootItem.lengthUs > 0
                implicitHeight: Math.max(10, Math.round(12 * fullRep.uiScale))

                property bool isSeeking: false
                property real seekRatio: 0

                readonly property real displayRatio: isSeeking
                    ? seekRatio
                    : (fullRep.rootItem.lengthUs > 0 ? Math.max(0, Math.min(1, fullRep.rootItem.positionUs / fullRep.rootItem.lengthUs)) : 0)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: (scrubMouse.containsMouse || scrubberWrap.isSeeking)
                        ? Math.max(5, Math.round(5.5 * fullRep.uiScale))
                        : Math.max(3, Math.round(4 * fullRep.uiScale))
                    radius: height / 2
                    color: "#2cffffff"
                    Behavior on height { NumberAnimation { duration: 120 } }

                    Rectangle {
                        id: scrubFill
                        width: Math.round(parent.width * scrubberWrap.displayRatio)
                        height: parent.height
                        radius: height / 2
                        color: "#ffffff"
                    }

                    Rectangle {
                        width: (scrubMouse.containsMouse || scrubberWrap.isSeeking)
                            ? Math.round(11 * fullRep.uiScale)
                            : Math.round(8 * fullRep.uiScale)
                        height: width
                        radius: width / 2
                        color: "#ffffff"
                        anchors.verticalCenter: parent.verticalCenter
                        x: Math.max(0, Math.min(parent.width - width, scrubFill.width - width / 2))
                        Behavior on width { NumberAnimation { duration: 120 } }
                    }
                }

                MouseArea {
                    id: scrubMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    preventStealing: true
                    onPressed: (mouse) => {
                        if (fullRep.rootItem.lengthUs <= 0) return;
                        scrubberWrap.isSeeking = true;
                        scrubberWrap.seekRatio = Math.max(0, Math.min(1, mouse.x / width));
                    }
                    onPositionChanged: (mouse) => {
                        if (pressed && scrubberWrap.isSeeking) {
                            scrubberWrap.seekRatio = Math.max(0, Math.min(1, mouse.x / width));
                        }
                    }
                    onReleased: {
                        if (!scrubberWrap.isSeeking) return;
                        var targetUs = Math.round(fullRep.rootItem.lengthUs * scrubberWrap.seekRatio);
                        scrubberWrap.isSeeking = false;
                        fullRep.rootItem.positionUs = targetUs;
                        fullRep.rootItem.sendAction("seek", targetUs);
                    }
                    onCanceled: scrubberWrap.isSeeking = false
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: fullRep.showProgress && fullRep.rootItem.playerActive && fullRep.rootItem.lengthUs > 0
                QQC2.Label {
                    text: scrubberWrap.isSeeking
                        ? fullRep.rootItem.formatTime(Math.round(fullRep.rootItem.lengthUs * scrubberWrap.seekRatio))
                        : fullRep.rootItem.formatTime(fullRep.rootItem.positionUs)
                    color: "#8e8e95"
                    font.family: fullRep.fontFamily
                    font.pixelSize: fullRep.fontCaptionPx
                }
                Item { Layout.fillWidth: true }
                QQC2.Label {
                    text: fullRep.rootItem.formatTime(fullRep.rootItem.lengthUs)
                    color: "#8e8e95"
                    font.family: fullRep.fontFamily
                    font.pixelSize: fullRep.fontCaptionPx
                }
            }
        }

        // 3. Middle-Right: Transport Controls (Prev, Unified Play/Pause, Next)
        RowLayout {
            Layout.alignment: Qt.AlignVCenter
            spacing: Math.round(6 * fullRep.uiScale)

            QQC2.ToolButton {
                implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.9 * fullRep.uiScale)
                implicitHeight: implicitWidth
                padding: 0
                onClicked: fullRep.handlePrevClick()
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: "Сначала (2× — предыдущий)"
                background: Rectangle {
                    radius: width / 2
                    color: parent.hovered ? "#20ffffff" : "transparent"
                }
                contentItem: Canvas {
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Component.onCompleted: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        var s = Math.min(width, height) * 0.46;
                        var ox = (width - s) / 2;
                        var oy = (height - s) / 2;
                        ctx.fillStyle = "#ffffff";
                        var barW = Math.max(2, s * 0.16);
                        ctx.fillRect(ox + s * 0.08, oy + s * 0.1, barW, s * 0.8);
                        ctx.beginPath();
                        ctx.moveTo(ox + s * 0.92, oy + s * 0.1);
                        ctx.lineTo(ox + s * 0.30, oy + s * 0.5);
                        ctx.lineTo(ox + s * 0.92, oy + s * 0.9);
                        ctx.closePath();
                        ctx.fill();
                    }
                }
            }

            // Unified Crisp White Play/Pause Circle
            QQC2.ToolButton {
                implicitWidth: Math.round(Kirigami.Units.gridUnit * 2.55 * fullRep.uiScale)
                implicitHeight: implicitWidth
                padding: 0
                onClicked: fullRep.togglePlayPause()
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: fullRep.rootItem.playbackStatus === "Playing" ? "Пауза" : "Плей"
                background: Rectangle {
                    radius: width / 2
                    color: parent.down ? "#dcdce0" : (parent.hovered ? "#f2f2f5" : "#ffffff")
                }
                contentItem: Canvas {
                    property bool isPlaying: fullRep.rootItem.playbackStatus === "Playing"
                    onIsPlayingChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        ctx.fillStyle = "#18181c";
                        if (isPlaying) {
                            var s = Math.min(width, height) * 0.38;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2;
                            var barW = Math.max(2.5, s * 0.28);
                            ctx.fillRect(ox + s * 0.12, oy, barW, s);
                            ctx.fillRect(ox + s * 0.88 - barW, oy, barW, s);
                        } else {
                            var s2 = Math.min(width, height) * 0.40;
                            var ox2 = (width - s2) / 2 + s2 * 0.12;
                            var oy2 = (height - s2) / 2;
                            ctx.beginPath();
                            ctx.moveTo(ox2, oy2);
                            ctx.lineTo(ox2 + s2 * 0.86, oy2 + s2 * 0.5);
                            ctx.lineTo(ox2, oy2 + s2);
                            ctx.closePath();
                            ctx.fill();
                        }
                    }
                }
            }

            QQC2.ToolButton {
                implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.9 * fullRep.uiScale)
                implicitHeight: implicitWidth
                padding: 0
                onClicked: fullRep.rootItem.sendAction("next")
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: "Следующий"
                background: Rectangle {
                    radius: width / 2
                    color: parent.hovered ? "#20ffffff" : "transparent"
                }
                contentItem: Canvas {
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Component.onCompleted: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        var s = Math.min(width, height) * 0.46;
                        var ox = (width - s) / 2;
                        var oy = (height - s) / 2;
                        ctx.fillStyle = "#ffffff";
                        var barW = Math.max(2, s * 0.16);
                        ctx.beginPath();
                        ctx.moveTo(ox + s * 0.08, oy + s * 0.1);
                        ctx.lineTo(ox + s * 0.70, oy + s * 0.5);
                        ctx.lineTo(ox + s * 0.08, oy + s * 0.9);
                        ctx.closePath();
                        ctx.fill();
                        ctx.fillRect(ox + s * 0.92 - barW, oy + s * 0.1, barW, s * 0.8);
                    }
                }
            }
        }

        // Subtle vertical divider (Minimalist Strip+)
        Rectangle {
            Layout.preferredWidth: 1
            Layout.fillHeight: true
            Layout.topMargin: Math.round(6 * fullRep.uiScale)
            Layout.bottomMargin: Math.round(6 * fullRep.uiScale)
            color: "#22ffffff"
        }

        // 4. Right: Action Icons Row + Quick-Switch Pill Chips (Minimalist Strip+)
        ColumnLayout {
            Layout.alignment: Qt.AlignVCenter
            spacing: Math.round(6 * fullRep.uiScale)

            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: Math.round(4 * fullRep.uiScale)

                // Like (Heart)
                QQC2.ToolButton {
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.rootItem.sendAction("like")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Нравится"
                    background: Rectangle {
                        radius: width / 2
                        color: fullRep.rootItem.isLiked ? "#2cff2d55" : (parent.hovered ? "#20ffffff" : "transparent")
                    }
                    contentItem: Canvas {
                        property bool liked: fullRep.rootItem.isLiked
                        onLikedChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.56;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2 + s * 0.06;
                            ctx.beginPath();
                            ctx.moveTo(ox + s * 0.5, oy + s * 0.88);
                            ctx.bezierCurveTo(ox + s * 0.08, oy + s * 0.62, ox, oy + s * 0.34, ox + s * 0.14, oy + s * 0.16);
                            ctx.bezierCurveTo(ox + s * 0.27, oy, ox + s * 0.46, oy + s * 0.08, ox + s * 0.5, oy + s * 0.24);
                            ctx.bezierCurveTo(ox + s * 0.54, oy + s * 0.08, ox + s * 0.73, oy, ox + s * 0.86, oy + s * 0.16);
                            ctx.bezierCurveTo(ox + s, oy + s * 0.34, ox + s * 0.92, oy + s * 0.62, ox + s * 0.5, oy + s * 0.88);
                            ctx.closePath();
                            if (liked) {
                                ctx.fillStyle = "#ff2d55";
                                ctx.fill();
                            } else {
                                ctx.strokeStyle = "#d8d8de";
                                ctx.lineWidth = Math.max(1.4, s * 0.11);
                                ctx.stroke();
                            }
                        }
                    }
                }

                // Dislike ("Не рекомендовать")
                QQC2.ToolButton {
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.rootItem.sendAction("dislike")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Не рекомендовать"
                    background: Rectangle {
                        radius: width / 2
                        color: fullRep.rootItem.isDisliked ? "#2cff2d55" : (parent.hovered ? "#20ffffff" : "transparent")
                    }
                    contentItem: Canvas {
                        property bool disliked: fullRep.rootItem.isDisliked
                        onDislikedChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.52;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2;
                            ctx.strokeStyle = disliked ? "#ff2d55" : "#d8d8de";
                            ctx.lineWidth = Math.max(1.5, s * 0.11);
                            ctx.lineCap = "round";
                            ctx.beginPath();
                            ctx.arc(ox + s * 0.5, oy + s * 0.5, s * 0.38, 0, Math.PI * 2);
                            ctx.stroke();
                            ctx.beginPath();
                            ctx.moveTo(ox + s * 0.32, oy + s * 0.32);
                            ctx.lineTo(ox + s * 0.68, oy + s * 0.68);
                            ctx.moveTo(ox + s * 0.68, oy + s * 0.32);
                            ctx.lineTo(ox + s * 0.32, oy + s * 0.68);
                            ctx.stroke();
                        }
                    }
                }

                // Download
                QQC2.ToolButton {
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.rootItem.sendAction("download")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Скачать трек"
                    background: Rectangle {
                        radius: width / 2
                        color: parent.hovered ? "#20ffffff" : "transparent"
                    }
                    contentItem: Canvas {
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.52;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2;
                            ctx.strokeStyle = "#d8d8de";
                            ctx.lineWidth = Math.max(1.5, s * 0.12);
                            ctx.lineCap = "round";
                            ctx.lineJoin = "round";
                            ctx.beginPath();
                            ctx.moveTo(ox + s * 0.5, oy + s * 0.12);
                            ctx.lineTo(ox + s * 0.5, oy + s * 0.68);
                            ctx.moveTo(ox + s * 0.24, oy + s * 0.44);
                            ctx.lineTo(ox + s * 0.5, oy + s * 0.70);
                            ctx.lineTo(ox + s * 0.76, oy + s * 0.44);
                            ctx.moveTo(ox + s * 0.14, oy + s * 0.88);
                            ctx.lineTo(ox + s * 0.86, oy + s * 0.88);
                            ctx.stroke();
                        }
                    }
                }

                // Equalizer button + popup (hybrid: mpv presets + system EQ)
                QQC2.ToolButton {
                    id: eqBtn
                    visible: fullRep.rootItem.hasToken || fullRep.rootItem.systemEqAvailable || fullRep.rootItem.eqAvailable
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.toggleEqPopup()
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: fullRep.rootItem.eqAvailable ? "Эквалайзер" : (fullRep.rootItem.systemEqAvailable ? "Эквалайзер (системный)" : "Эквалайзер")
                    background: Rectangle {
                        radius: width / 2
                        color: (parent.hovered || eqPopup.opened) ? "#20ffffff" : "transparent"
                    }
                    contentItem: Canvas {
                        property string preset: fullRep.rootItem.eqPreset
                        property bool available: fullRep.rootItem.eqAvailable
                        onPresetChanged: requestPaint()
                        onAvailableChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var active = available && preset !== "off";
                            ctx.strokeStyle = active ? fullRep.accent : (available ? "#d8d8de" : "#88888e");
                            ctx.lineWidth = Math.max(1.4, width * 0.07);
                            ctx.lineCap = "round";
                            var bars = [0.35, 0.75, 0.5, 0.9, 0.45];
                            var gap = width / (bars.length + 1);
                            for (var i = 0; i < bars.length; i++) {
                                var x = gap * (i + 1);
                                var h = height * 0.55 * bars[i];
                                var my = height / 2;
                                ctx.beginPath();
                                ctx.moveTo(x, my - h / 2);
                                ctx.lineTo(x, my + h / 2);
                                ctx.stroke();
                            }
                        }
                    }

                    QQC2.Popup {
                        id: eqPopup
                        parent: eqBtn
                        property real desiredX: Math.round((eqBtn.width - width) / 2)
                        property real desiredY: -height - Math.round(10 * fullRep.uiScale)
                        property point fittedPos: fullRep.popupFittedPos(eqBtn, desiredX, desiredY,
                                                                          eqBtn.height + Math.round(10 * fullRep.uiScale),
                                                                          width, height)
                        x: fittedPos.x
                        y: fittedPos.y
                        width: fullRep.popupFitWidth(eqBtn, Math.round(240 * fullRep.popupScale))
                        padding: Math.round(8 * fullRep.uiScale)
                        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutsideParent

                        background: Rectangle {
                            radius: Math.round(16 * fullRep.uiScale)
                            color: fullRep.menuBg
                            border.width: 1
                            border.color: fullRep.menuBorder
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: Math.max(0, parent.radius - 1)
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.06)
                            }
                        }

                        contentItem: ColumnLayout {
                            spacing: Math.round(4 * fullRep.uiScale)

                            QQC2.Label {
                                text: "Эквалайзер"
                                color: fullRep.menuText
                                font.family: fullRep.fontFamily
                                font.weight: Font.DemiBold
                                font.pixelSize: fullRep.fontTitlePx
                            }

                            QQC2.Label {
                                visible: fullRep.rootItem.eqStatusReady && !fullRep.rootItem.eqAvailable
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: fullRep.rootItem.hasToken
                                    ? "Встроенные пресеты сейчас недоступны (ожидание ответа плеера)."
                                    : "Встроенные пресеты работают в режиме токена (mpv). Включите токен в настройках виджета или используйте системный эквалайзер."
                                color: fullRep.menuSubText
                                font.family: fullRep.fontFamily
                                font.pixelSize: fullRep.fontMicroPx
                            }

                            QQC2.Label {
                                visible: !fullRep.rootItem.eqStatusReady
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: "Загружаю состояние эквалайзера…"
                                color: fullRep.menuSubText
                                font.family: fullRep.fontFamily
                                font.pixelSize: fullRep.fontMicroPx
                            }

                            Repeater {
                                model: fullRep.rootItem.eqPresets
                                delegate: QQC2.Button {
                                    required property var modelData
                                    required property int index
                                    readonly property bool selected: fullRep.rootItem.eqPreset === modelData.id
                                    Layout.fillWidth: true
                                    enabled: fullRep.rootItem.eqAvailable
                                    flat: true
                                    text: (fullRep.rootItem.eqPreset === modelData.id ? "✓  " : "   ") + modelData.label
                                    onClicked: {
                                        fullRep.rootItem.eqPreset = modelData.id;
                                        fullRep.rootItem.sendAction("set_eq", modelData.id);
                                    }
                                    contentItem: QQC2.Label {
                                        text: parent.text
                                        color: fullRep.rootItem.eqAvailable ? fullRep.menuText : fullRep.menuSubText
                                        font.family: fullRep.fontFamily
                                        font.weight: parent.selected ? Font.Medium : Font.Normal
                                        font.pixelSize: fullRep.fontBodyPx
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                    }
                                    background: Rectangle {
                                        radius: Math.round(8 * fullRep.uiScale)
                                        color: parent.hovered && fullRep.rootItem.eqAvailable ? fullRep.menuHover : "transparent"
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.topMargin: Math.round(2 * fullRep.uiScale)
                                Layout.bottomMargin: Math.round(2 * fullRep.uiScale)
                                height: 1
                                color: fullRep.menuBorder
                            }

                            QQC2.Button {
                                Layout.fillWidth: true
                                flat: true
                                text: fullRep.rootItem.systemEqAvailable
                                    ? ("Системный эквалайзер (" + fullRep.rootItem.systemEqName + ")")
                                    : "Системный эквалайзер (не установлен)"
                                onClicked: fullRep.rootItem.sendAction("open_system_eq")
                                contentItem: QQC2.Label {
                                    text: parent.text
                                    color: fullRep.menuText
                                    font.family: fullRep.fontFamily
                                    font.weight: Font.Medium
                                    font.pixelSize: fullRep.fontBodyPx
                                    verticalAlignment: Text.AlignVCenter
                                    elide: Text.ElideRight
                                }
                                background: Rectangle {
                                    radius: Math.round(8 * fullRep.uiScale)
                                    color: parent.hovered ? fullRep.menuHover : "transparent"
                                }
                            }

                            QQC2.Label {
                                visible: !fullRep.rootItem.systemEqAvailable
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: "Совет: установите Easy Effects для системного эквалайзера (PipeWire). Установить можно через менеджер пакетов вашего дистрибутива или как Flatpak (com.github.wwmm.easyeffects). Также поддерживаются JamesDSP и PulseEffects."
                                color: fullRep.menuSubText
                                font.family: fullRep.fontFamily
                                font.pixelSize: fullRep.fontMicroPx
                            }
                        }
                    }
                }

                // Volume Icon Button + Vertical Hover Slider Popup
                QQC2.ToolButton {
                    id: volBtn
                    visible: fullRep.showVolume
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.toggleMute()
                    background: Rectangle {
                        radius: width / 2
                        color: (volBtnHover.hovered || volPopup.opened) ? fullRep.menuHover : "transparent"
                    }

                    HoverHandler {
                        id: volBtnHover
                        onHoveredChanged: fullRep.updateVolumePopupState()
                    }

                    contentItem: Canvas {
                        property real vol: fullRep.rootItem.volume
                        onVolChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.62;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2;
                            ctx.fillStyle = vol > 0.01 ? "#d8d8de" : "#ff453a";
                            ctx.strokeStyle = vol > 0.01 ? "#d8d8de" : "#ff453a";
                            ctx.lineWidth = Math.max(1.3, s * 0.11);
                            ctx.lineCap = "round";
                            ctx.beginPath();
                            ctx.moveTo(ox + s * 0.08, oy + s * 0.36);
                            ctx.lineTo(ox + s * 0.28, oy + s * 0.36);
                            ctx.lineTo(ox + s * 0.52, oy + s * 0.16);
                            ctx.lineTo(ox + s * 0.52, oy + s * 0.84);
                            ctx.lineTo(ox + s * 0.28, oy + s * 0.64);
                            ctx.lineTo(ox + s * 0.08, oy + s * 0.64);
                            ctx.closePath();
                            ctx.fill();
                            if (vol > 0.01) {
                                ctx.beginPath();
                                ctx.arc(ox + s * 0.54, oy + s * 0.5, s * 0.22, -0.7, 0.7);
                                ctx.stroke();
                                if (vol >= 0.45) {
                                    ctx.beginPath();
                                    ctx.arc(ox + s * 0.54, oy + s * 0.5, s * 0.38, -0.75, 0.75);
                                    ctx.stroke();
                                }
                            } else {
                                ctx.beginPath();
                                ctx.moveTo(ox + s * 0.68, oy + s * 0.34);
                                ctx.lineTo(ox + s * 0.94, oy + s * 0.66);
                                ctx.moveTo(ox + s * 0.94, oy + s * 0.34);
                                ctx.lineTo(ox + s * 0.68, oy + s * 0.66);
                                ctx.stroke();
                            }
                        }
                    }

                    // Apple-like compact volume popup
                    QQC2.Popup {
                        id: volPopup
                        parent: volBtn
                        property real desiredX: Math.round((volBtn.width - width) / 2)
                        property real desiredY: -height - Math.round(10 * fullRep.uiScale)
                        property point fittedPos: fullRep.popupFittedPos(volBtn, desiredX, desiredY,
                                                                          volBtn.height + Math.round(10 * fullRep.uiScale),
                                                                          width, height)
                        x: fittedPos.x
                        y: fittedPos.y
                        width: fullRep.popupFitWidth(volBtn, Math.round(52 * fullRep.popupScale))
                        height: Math.round(126 * fullRep.uiScale)
                        padding: Math.round(7 * fullRep.uiScale)
                        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutsideParent
                        enter: Transition {
                            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 110 }
                            NumberAnimation { property: "scale"; from: 0.96; to: 1; duration: 130; easing.type: Easing.OutCubic }
                        }
                        exit: Transition {
                            NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 80 }
                        }

                        background: Rectangle {
                            radius: Math.round(16 * fullRep.uiScale)
                            color: fullRep.menuBg
                            border.width: 1
                            border.color: fullRep.menuBorder

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: Math.max(0, parent.radius - 1)
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, 0.06)
                            }
                        }

                        contentItem: Item {
                            anchors.fill: parent

                            HoverHandler {
                                id: volPopupHover
                                onHoveredChanged: fullRep.updateVolumePopupState()
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: Math.round(6 * fullRep.uiScale)

                                QQC2.Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: Math.round(fullRep.rootItem.volume * 100) + "%"
                                    color: fullRep.menuSubText
                                    font.family: fullRep.fontFamily
                                    font.weight: Font.Medium
                                    font.pixelSize: fullRep.fontCalloutPx
                                }

                                Item {
                                    id: vTrackArea
                                    Layout.fillHeight: true
                                    Layout.alignment: Qt.AlignHCenter
                                    width: Math.round(24 * fullRep.uiScale)

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: Math.max(5, Math.round(6 * fullRep.uiScale))
                                        height: parent.height
                                        radius: width / 2
                                        color: Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.12)

                                        Rectangle {
                                            anchors.bottom: parent.bottom
                                            width: parent.width
                                            height: Math.round(parent.height * Math.max(0, Math.min(1, fullRep.rootItem.volume)))
                                            radius: width / 2
                                            color: fullRep.menuHighlight
                                            Behavior on height { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                        }

                                        Rectangle {
                                            width: Math.round(14 * fullRep.uiScale)
                                            height: width
                                            radius: width / 2
                                            color: "#ffffff"
                                            border.width: 1
                                            border.color: Qt.rgba(0, 0, 0, 0.12)
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            y: Math.max(0, Math.min(parent.height - height, parent.height * (1 - fullRep.rootItem.volume) - height / 2))
                                            Behavior on y { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                        }
                                    }

                                    MouseArea {
                                        id: volDragMouse
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        preventStealing: true
                                        onPressed: (mouse) => updateVolY(mouse.y)
                                        onPositionChanged: (mouse) => { if (pressed) updateVolY(mouse.y); }
                                        onReleased: fullRep.updateVolumePopupState()
                                        onWheel: (wheel) => {
                                            var step = wheel.angleDelta.y > 0 ? 0.05 : -0.05;
                                            var v = Math.max(0, Math.min(1, fullRep.rootItem.volume + step));
                                            fullRep.rootItem.volume = v;
                                            fullRep.rootItem.sendAction("volume", v.toFixed(2));
                                        }
                                        function updateVolY(my) {
                                            var v = Math.max(0, Math.min(1, 1 - (my / height)));
                                            fullRep.rootItem.volume = v;
                                            fullRep.rootItem.sendAction("volume", v.toFixed(2));
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Play Mode: Поочерёдно -> По кругу -> Вперемешку
                QQC2.ToolButton {
                    id: modeBtn
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.cyclePlayMode()
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: fullRep.rootItem.playMode === "loop"
                        ? "Режим: По кругу"
                        : (fullRep.rootItem.playMode === "shuffle" ? "Режим: Вперемешку" : "Режим: Поочерёдно")
                    background: Rectangle {
                        radius: width / 2
                        color: parent.hovered ? "#20ffffff" : "transparent"
                    }
                    contentItem: Canvas {
                        property string mode: fullRep.rootItem.playMode
                        property color accentCol: fullRep.accent
                        onModeChanged: requestPaint()
                        onAccentColChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        Component.onCompleted: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.56;
                            var ox = (width - s) / 2;
                            var oy = (height - s) / 2;
                            ctx.strokeStyle = (mode === "sequential") ? "#d8d8de" : accentCol;
                            ctx.fillStyle = ctx.strokeStyle;
                            ctx.lineWidth = Math.max(1.5, s * 0.11);
                            ctx.lineCap = "round";
                            ctx.lineJoin = "round";

                            if (mode === "loop") {
                                ctx.beginPath();
                                ctx.moveTo(ox + s * 0.15, oy + s * 0.45);
                                ctx.lineTo(ox + s * 0.15, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.82, oy + s * 0.28);
                                ctx.moveTo(ox + s * 0.68, oy + s * 0.14);
                                ctx.lineTo(ox + s * 0.85, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.68, oy + s * 0.42);
                                ctx.moveTo(ox + s * 0.85, oy + s * 0.55);
                                ctx.lineTo(ox + s * 0.85, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.18, oy + s * 0.72);
                                ctx.moveTo(ox + s * 0.32, oy + s * 0.58);
                                ctx.lineTo(ox + s * 0.15, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.32, oy + s * 0.86);
                                ctx.stroke();
                            } else if (mode === "shuffle") {
                                ctx.beginPath();
                                ctx.moveTo(ox + s * 0.12, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.38, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.62, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.86, oy + s * 0.72);
                                ctx.moveTo(ox + s * 0.12, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.38, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.62, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.86, oy + s * 0.28);
                                ctx.moveTo(ox + s * 0.74, oy + s * 0.16);
                                ctx.lineTo(ox + s * 0.88, oy + s * 0.28);
                                ctx.lineTo(ox + s * 0.74, oy + s * 0.40);
                                ctx.moveTo(ox + s * 0.74, oy + s * 0.60);
                                ctx.lineTo(ox + s * 0.88, oy + s * 0.72);
                                ctx.lineTo(ox + s * 0.74, oy + s * 0.84);
                                ctx.stroke();
                            } else {
                                ctx.beginPath();
                                ctx.moveTo(ox + s * 0.12, oy + s * 0.32);
                                ctx.lineTo(ox + s * 0.84, oy + s * 0.32);
                                ctx.moveTo(ox + s * 0.70, oy + s * 0.18);
                                ctx.lineTo(ox + s * 0.86, oy + s * 0.32);
                                ctx.lineTo(ox + s * 0.70, oy + s * 0.46);
                                ctx.moveTo(ox + s * 0.12, oy + s * 0.68);
                                ctx.lineTo(ox + s * 0.84, oy + s * 0.68);
                                ctx.moveTo(ox + s * 0.70, oy + s * 0.54);
                                ctx.lineTo(ox + s * 0.86, oy + s * 0.68);
                                ctx.lineTo(ox + s * 0.70, oy + s * 0.82);
                                ctx.stroke();
                            }
                        }
                    }
                }

                // Compact play-mode selector shown while wheel-scrolling
                QQC2.Popup {
                    id: modePopup
                    parent: modeBtn
                    property real desiredX: Math.round((modeBtn.width - width) / 2)
                    property real desiredY: modeBtn.height + Math.round(6 * fullRep.uiScale)
                    property point fittedPos: fullRep.popupFittedPos(modeBtn, desiredX, desiredY,
                                                                       -height - Math.round(8 * fullRep.uiScale),
                                                                       width, height)
                    x: fittedPos.x
                    y: fittedPos.y
                    width: fullRep.popupFitWidth(modeBtn, fullRep.modeMenuWidth())
                    height: implicitHeight
                    padding: Math.round(7 * fullRep.uiScale)
                    closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
                    onClosed: fullRep.modePopupFromWheel = false
                    background: Rectangle {
                        radius: fullRep.menuRadius
                        color: fullRep.menuBg
                        border.width: 1
                        border.color: fullRep.menuBorder
                    }
                    contentItem: ColumnLayout {
                        spacing: Math.round(3 * fullRep.uiScale)
                        Repeater {
                            model: [
                                { id: "sequential", label: "Поочерёдно" },
                                { id: "loop", label: "По кругу" },
                                { id: "shuffle", label: "Вперемешку" }
                            ]
                            delegate: QQC2.ItemDelegate {
                                required property var modelData
                                required property int index
                                readonly property bool selected: fullRep.rootItem.playMode === modelData.id
                                readonly property bool preview: fullRep.wheelModeIndex === index
                                Layout.fillWidth: true
                                implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.95 * fullRep.uiScale)
                                padding: Math.round(7 * fullRep.uiScale)
                                onClicked: {
                                    fullRep.wheelModeIndex = -1;
                                    fullRep.rootItem.playMode = modelData.id;
                                    fullRep.rootItem.sendAction("cycle_mode_to", modelData.id);
                                    modePopup.close();
                                }
                                background: Rectangle {
                                    radius: Math.round(10 * fullRep.uiScale)
                                    color: parent.down || preview ? fullRep.menuActive : (selected ? Qt.rgba(fullRep.menuHighlight.r, fullRep.menuHighlight.g, fullRep.menuHighlight.b, 0.10) : "transparent")
                                }
                                contentItem: RowLayout {
                                    spacing: Math.round(7 * fullRep.uiScale)
                                    QQC2.Label {
                                        Layout.fillWidth: true
                                        text: modelData.label
                                        color: fullRep.menuText
                                        font.family: fullRep.fontFamily
                                        font.weight: selected || preview ? Font.Medium : Font.Normal
                                        font.pixelSize: fullRep.fontBodyPx
                                    }
                                    Kirigami.Icon {
                                        Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.8 * fullRep.uiScale)
                                        Layout.preferredHeight: Layout.preferredWidth
                                        source: "checkmark"
                                        color: fullRep.menuHighlight
                                        visible: selected || preview
                                    }
                                }
                            }
                        }
                    }
                }

                // Settings Gear
                QQC2.ToolButton {
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    onClicked: fullRep.rootItem.Plasmoid.internalAction("configure").trigger()
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Настройки"
                    background: Rectangle {
                        radius: width / 2
                        color: parent.hovered ? "#20ffffff" : "transparent"
                    }
                    contentItem: Canvas {
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()
                        Component.onCompleted: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            var s = Math.min(width, height) * 0.56;
                            var cx = width / 2;
                            var cy = height / 2;
                            ctx.strokeStyle = "#d8d8de";
                            ctx.lineWidth = Math.max(1.5, s * 0.12);
                            ctx.lineCap = "round";
                            for (var i = 0; i < 8; i++) {
                                var a = (i * Math.PI) / 4;
                                ctx.beginPath();
                                ctx.moveTo(cx + Math.cos(a) * s * 0.32, cy + Math.sin(a) * s * 0.32);
                                ctx.lineTo(cx + Math.cos(a) * s * 0.46, cy + Math.sin(a) * s * 0.46);
                                ctx.stroke();
                            }
                            ctx.beginPath();
                            ctx.arc(cx, cy, s * 0.28, 0, Math.PI * 2);
                            ctx.stroke();
                        }
                    }
                }
            }

            // 3 Quick-Access Pill Buttons: Волна | Настроение | Коллекция
            RowLayout {
                id: chipRow
                visible: fullRep.showTitle
                Layout.alignment: Qt.AlignRight
                spacing: Math.round(6 * fullRep.uiScale)

                Repeater {
                    model: [
                        { label: "Волна", tab: 0 },
                        { label: "Настроение", tab: 1 },
                        { label: "Коллекция", tab: 2 }
                    ]
                    delegate: QQC2.Button {
                        id: navChip
                        required property var modelData
                        readonly property bool isTabOpen: wavePopup.opened && fullRep.waveMenuTab === modelData.tab
                        readonly property bool isModeActive: (modelData.tab === 2 && fullRep.activeStationId.indexOf("collection:") === 0)
                            || (modelData.tab === 1 && fullRep.activeStationId.indexOf("mood:") === 0)
                            || (modelData.tab === 0 && fullRep.activeStationId.indexOf("collection:") !== 0 && fullRep.activeStationId.indexOf("mood:") !== 0)
                        readonly property bool chipActive: isTabOpen || isModeActive
                        // expose refs for wheel handlers
                        Component.onCompleted: {
                            if (modelData.tab === 0) fullRep.waveChipBtnRef = navChip;
                            if (modelData.tab === 1) fullRep.moodChipBtnRef = navChip;
                            if (modelData.tab === 2) fullRep.collectionChipBtnRef = navChip;
                        }

                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.48 * fullRep.uiScale)
                        implicitWidth: navLbl.implicitWidth + Math.round(18 * fullRep.uiScale)
                        padding: 0
                        onClicked: {
                            if (wavePopup.opened && fullRep.waveMenuTab === modelData.tab) {
                                wavePopup.close();
                            } else {
                                var p = navChip.mapToItem(chipRow, 0, 0);
                                fullRep.wavePopupAnchorX = p.x;
                                fullRep.wavePopupAnchorW = navChip.width;
                                fullRep.waveMenuTab = modelData.tab;
                                if (!wavePopup.opened) {
                                    wavePopup.open();
                                }
                            }
                        }
                        background: Rectangle {
                            radius: height / 2
                            color: navChip.chipActive
                                ? Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, navChip.hovered ? 0.16 : 0.12)
                                : (navChip.hovered ? Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.08) : Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.05))
                            border.width: 1
                            border.color: navChip.chipActive
                                ? Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.18)
                                : Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.10)
                        }
                        contentItem: QQC2.Label {
                            id: navLbl
                            text: navChip.modelData.label
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: navChip.chipActive ? fullRep.menuText : fullRep.menuSubText
                            font.family: fullRep.fontFamily
                            font.weight: navChip.chipActive ? Font.DemiBold : Font.Medium
                            font.pixelSize: fullRep.fontCalloutPx
                        }
                    }
                }
            }
        }
    }

    // Системные уведомления: верхняя акцентная полоса внутри пилюли плазмоида.
    // Тянется по всей ширине, повторяет скругление верхних углов пилюли и плавно
    // растворяется книзу; не подменяет название трека и исполнителя.
    Canvas {
        id: statusRibbon
        z: 5
        readonly property int ribbonTextPx: fullRep.fontCalloutPx
        property color tint: fullRep.accent
        property real scaleFactor: fullRep.uiScale
        onTintChanged: requestPaint()
        onScaleFactorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        FontMetrics {
            id: statusRibbonMetrics
            font.family: fullRep.fontFamily
            font.pixelSize: statusRibbon.ribbonTextPx
        }
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Math.max(16, Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale))
        opacity: 0
        visible: opacity > 0.01
        states: State {
            name: "shown"
            when: fullRep.rootItem.statusMsg.length > 0
            PropertyChanges { target: statusRibbon; opacity: 1 }
        }
        transitions: Transition {
            NumberAnimation { property: "opacity"; duration: 150; easing.type: Easing.OutCubic }
        }
        onPaint: {
            var ctx = getContext("2d");
            var w = statusRibbon.width;
            var h = statusRibbon.height;
            var c = statusRibbon.tint;
            ctx.clearRect(0, 0, w, h);
            var r = Math.min(Math.round(22 * statusRibbon.scaleFactor), w / 2, h);
            var g = ctx.createLinearGradient(0, 0, 0, h);
            g.addColorStop(0.0, Qt.rgba(c.r, c.g, c.b, 0.32));
            g.addColorStop(0.55, Qt.rgba(c.r, c.g, c.b, 0.13));
            g.addColorStop(1.0, Qt.rgba(c.r, c.g, c.b, 0.0));
            ctx.fillStyle = g;
            ctx.beginPath();
            ctx.moveTo(0, h);
            ctx.lineTo(0, r);
            ctx.arc(r, r, r, Math.PI, 1.5 * Math.PI);
            ctx.lineTo(w - r, 0);
            ctx.arc(w - r, r, r, 1.5 * Math.PI, 2 * Math.PI);
            ctx.lineTo(w, h);
            ctx.closePath();
            ctx.fill();
        }

        RowLayout {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: Math.round(5 * fullRep.uiScale)
            width: Math.min(parent.width - Math.round(48 * fullRep.uiScale),
                            fullRep.menuTextWidth(fullRep.rootItem.statusMsg, statusRibbonMetrics) + Math.round(24 * fullRep.uiScale))
            spacing: Math.round(6 * fullRep.uiScale)

            Rectangle {
                Layout.preferredWidth: Math.max(4, Math.round(5 * fullRep.uiScale))
                Layout.preferredHeight: Layout.preferredWidth
                radius: width / 2
                color: fullRep.accent
            }

            QQC2.Label {
                Layout.fillWidth: true
                text: fullRep.rootItem.statusMsg
                color: "#ffffff"
                font.family: fullRep.fontFamily
                font.weight: Font.Medium
                font.pixelSize: statusRibbon.ribbonTextPx
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                maximumLineCount: 1
            }
        }
    }
    }

    // Wave / Moods / Artists / Collection Selector Popup
    QQC2.Popup {
        id: wavePopup
        parent: chipRow
        property real desiredX: Math.round(fullRep.wavePopupAnchorX + (fullRep.wavePopupAnchorW - width) / 2)
        property real desiredY: -height - Math.round(10 * fullRep.uiScale)
        property point fittedPos: fullRep.popupFittedPos(chipRow, desiredX, desiredY,
                                                           chipRow.height + Math.round(10 * fullRep.uiScale),
                                                           width, height)
        x: fittedPos.x
        y: fittedPos.y
        width: fullRep.popupFitWidth(chipRow, fullRep.waveMenuWidth())
        height: Math.min(Math.round(Kirigami.Units.gridUnit * 17 * fullRep.uiScale), Math.round(implicitContentHeight + topPadding + bottomPadding))
        padding: Math.round(10 * fullRep.uiScale)
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onClosed: {
            // Если выбор сделан колёсиком — применяем при закрытии меню (не ждём таймер).
            if (fullRep.wheelWaveIndex >= 0 && waveApplyTimer.running) { waveApplyTimer.stop(); fullRep.applyWheelWave(); }
            else if (fullRep.wheelWaveIndex >= 0) { fullRep.wheelWaveIndex = -1; }

            if (fullRep.wheelMoodIndex >= 0 && moodApplyTimer.running) { moodApplyTimer.stop(); fullRep.applyWheelMood(); }
            else if (fullRep.wheelMoodIndex >= 0) { fullRep.wheelMoodIndex = -1; }

            if (fullRep.wheelCollectionIndex >= 0 && collectionApplyTimer.running) { collectionApplyTimer.stop(); fullRep.applyWheelCollection(); }
            else if (fullRep.wheelCollectionIndex >= 0) { fullRep.wheelCollectionIndex = -1; }
        }
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 }
            NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: 130; easing.type: Easing.OutCubic }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 80 }
        }

        background: Rectangle {
            radius: fullRep.menuRadius
            color: fullRep.menuBg
            border.width: 1
            border.color: fullRep.menuBorder

            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(0, parent.radius - 1)
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.06)
            }
        }

        contentItem: ColumnLayout {
            spacing: Math.round(6 * fullRep.uiScale)

            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(6 * fullRep.uiScale)

                QQC2.Label {
                    Layout.fillWidth: true
                    text: fullRep.waveMenuTab === 0 ? "Волны" : (fullRep.waveMenuTab === 1 ? "Настроение" : "Коллекция")
                    color: fullRep.menuSubText
                    font.family: fullRep.fontFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: fullRep.fontTitlePx
                }

                QQC2.ToolButton {
                    id: createPlaylistBtn
                    visible: fullRep.waveMenuTab === 2 && fullRep.rootItem.hasToken
                    icon.name: "list-add"
                    implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.6 * fullRep.uiScale)
                    implicitHeight: implicitWidth
                    padding: 0
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Создать плейлист"
                    onClicked: fullRep.openPlaylistDialog("create", "", "")
                }
            }

            // Tab 0: Волны & В стиле артистов
            QQC2.ScrollView {
                visible: fullRep.waveMenuTab === 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

                ListView {
                    id: waveListView
                    width: parent.width
                    spacing: Math.round(3 * fullRep.uiScale)
                    model: {
                        var arr = [];
                        for (var i = 0; i < fullRep.baseWaves.length; i++) {
                            arr.push({
                                title: fullRep.baseWaves[i].title,
                                sub: "",
                                station: fullRep.baseWaves[i].station,
                                color: fullRep.baseWaves[i].color,
                                isArtist: false
                            });
                        }
                        var artists = fullRep.rootItem.recentArtists || [];
                        for (var j = 0; j < artists.length; j++) {
                            if (artists[j].name) {
                                arr.push({
                                    title: artists[j].name,
                                    sub: "В стиле артиста",
                                    station: "__in_style__:" + artists[j].name,
                                    color: "#bf5af2",
                                    isArtist: true
                                });
                            }
                        }
                        return arr;
                    }
                    delegate: QQC2.ItemDelegate {
                        required property var modelData
                        required property int index
                        readonly property bool selected: fullRep.activeStationId === modelData.station
                        readonly property bool wheelPreview: fullRep.waveMenuTab === 0 && fullRep.wheelWaveIndex === index
                        width: ListView.view.width
                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.95 * fullRep.uiScale)
                        onClicked: {
                            wavePopup.close();
                            fullRep.activeStationId = modelData.station;
                            if (modelData.isArtist) {
                                fullRep.rootItem.sendAction("in_style", "\"" + modelData.title.replace(/"/g, "") + "\"");
                            } else {
                                fullRep.rootItem.sendAction("station", modelData.station);
                            }
                        }
                        padding: Math.round(7 * fullRep.uiScale)
                        background: Rectangle {
                            radius: Math.round(10 * fullRep.uiScale)
                            color: parent.down || wheelPreview ? fullRep.menuActive : (parent.hovered || parent.highlighted ? fullRep.menuHover : "transparent")
                        }
                        contentItem: RowLayout {
                            spacing: Math.round(7 * fullRep.uiScale)
                            Rectangle {
                                Layout.preferredWidth: Math.round(9 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                radius: width / 2
                                color: modelData.color
                            }
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.sub.length > 0 ? (modelData.title + " · " + modelData.sub) : modelData.title
                                color: fullRep.menuText
                                font.family: fullRep.fontFamily
                                font.weight: selected ? Font.Medium : Font.Normal
                                font.pixelSize: fullRep.fontBodyPx
                                elide: Text.ElideRight
                            }
                            Kirigami.Icon {
                                Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.8 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                source: "checkmark"
                                color: fullRep.menuHighlight
                                visible: selected
                            }
                        }
                    }
                }
            }

            // Tab 1: Настроение
            QQC2.ScrollView {
                visible: fullRep.waveMenuTab === 1
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

                ListView {
                    id: moodListView
                    width: parent.width
                    spacing: Math.round(3 * fullRep.uiScale)
                    model: fullRep.rootItem.moods
                    delegate: QQC2.ItemDelegate {
                        required property var modelData
                        required property int index
                        readonly property bool selected: fullRep.rootItem.moodIndex === index
                        readonly property bool wheelPreview: fullRep.waveMenuTab === 1 && fullRep.wheelMoodIndex === index
                        width: ListView.view.width
                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.95 * fullRep.uiScale)
                        onClicked: {
                            wavePopup.close();
                            fullRep.activeStationId = modelData.station;
                            fullRep.rootItem.moodIndex = index;
                            fullRep.rootItem.triggerStationSwitch();
                        }
                        padding: Math.round(7 * fullRep.uiScale)
                        background: Rectangle {
                            radius: Math.round(10 * fullRep.uiScale)
                            color: parent.down || wheelPreview ? fullRep.menuActive : (parent.hovered || parent.highlighted ? fullRep.menuHover : "transparent")
                        }
                        contentItem: RowLayout {
                            spacing: Math.round(7 * fullRep.uiScale)
                            Rectangle {
                                Layout.preferredWidth: Math.round(9 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                radius: width / 2
                                color: modelData.color
                            }
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: fullRep.menuText
                                font.family: fullRep.fontFamily
                                font.weight: selected ? Font.Medium : Font.Normal
                                font.pixelSize: fullRep.fontBodyPx
                                elide: Text.ElideRight
                            }
                            Kirigami.Icon {
                                Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.8 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                source: "checkmark"
                                color: fullRep.menuHighlight
                                visible: selected
                            }
                        }
                    }
                }
            }

            // Tab 2: Моя коллекция
            QQC2.ScrollView {
                visible: fullRep.waveMenuTab === 2
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

                ListView {
                    id: collectionListView
                    width: parent.width
                    spacing: Math.round(3 * fullRep.uiScale)
                    model: fullRep.rootItem.collections || [{ id: "likes", title: "Мне нравится", count: 0 }]
                    delegate: QQC2.ItemDelegate {
                        id: collectionItem
                        required property var modelData
                        required property int index
                        readonly property bool selected: fullRep.activeStationId === "collection:" + modelData.id
                        readonly property bool wheelPreview: fullRep.waveMenuTab === 2 && fullRep.wheelCollectionIndex === index
                        width: ListView.view.width
                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.95 * fullRep.uiScale)
                        onClicked: {
                            wavePopup.close();
                            fullRep.rootItem.collectionTitle = modelData.title;
                            fullRep.activeStationId = "collection:" + modelData.id;
                            if (!fullRep.rootItem.hasToken) {
                                fullRep.rootItem.collectionTracks = [];
                                fullRep.rootItem.collectionDrawerOpen = true;
                            } else {
                                fullRep.rootItem.sendAction("collection_list", modelData.id);
                            }
                        }
                        padding: Math.round(7 * fullRep.uiScale)
                        background: Rectangle {
                            radius: Math.round(10 * fullRep.uiScale)
                            color: parent.down || wheelPreview ? fullRep.menuActive : (parent.hovered || parent.highlighted ? fullRep.menuHover : "transparent")
                        }
                        contentItem: RowLayout {
                            spacing: Math.round(6 * fullRep.uiScale)
                            Kirigami.Icon {
                                Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.9 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                source: modelData.id === "likes" ? "favorite" : "folder-symbolic"
                                color: selected ? fullRep.menuHighlight : fullRep.menuSubText
                            }
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.count > 0 ? (modelData.title + " (" + modelData.count + ")") : modelData.title
                                color: fullRep.menuText
                                font.family: fullRep.fontFamily
                                font.weight: selected ? Font.Medium : Font.Normal
                                font.pixelSize: fullRep.fontBodyPx
                                elide: Text.ElideRight
                            }
                            Kirigami.Icon {
                                Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.8 * fullRep.uiScale)
                                Layout.preferredHeight: Layout.preferredWidth
                                source: "checkmark"
                                color: fullRep.menuHighlight
                                visible: selected
                            }
                            QQC2.ToolButton {
                                id: renamePlaylistBtn
                                visible: modelData.id !== "likes" && fullRep.rootItem.hasToken
                                icon.name: "edit-entry"
                                implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.5 * fullRep.uiScale)
                                implicitHeight: implicitWidth
                                padding: 0
                                z: 2
                                opacity: renamePlaylistBtn.hovered || collectionItem.hovered ? 1 : 0.5
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: "Переименовать плейлист"
                                onClicked: fullRep.openPlaylistDialog("rename", String(modelData.id), String(modelData.title))
                            }
                            QQC2.ToolButton {
                                id: deletePlaylistBtn
                                visible: modelData.id !== "likes" && fullRep.rootItem.hasToken
                                icon.name: "edit-delete"
                                implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.5 * fullRep.uiScale)
                                implicitHeight: implicitWidth
                                padding: 0
                                z: 2
                                opacity: deletePlaylistBtn.hovered || collectionItem.hovered ? 1 : 0.5
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: "Удалить плейлист"
                                onClicked: fullRep.openPlaylistDialog("delete", String(modelData.id), String(modelData.title))
                            }
                        }
                    }
                }
            }
        }
    }

    // Dialog: create / rename / delete a playlist
    QQC2.Popup {
        id: playlistDialog
        parent: fullRep
        property string editMode: "create"
        property string editKind: ""
        property string editTitle: ""
        property real desiredX: Math.round((fullRep.width - width) / 2)
        property real desiredY: Math.round((fullRep.height - height) / 2)
        property point fittedPos: fullRep.popupClampLocal(fullRep, desiredX, desiredY, width, height)
        x: fittedPos.x
        y: fittedPos.y
        width: fullRep.popupFitWidth(fullRep, fullRep.playlistDialogWidth())
        height: implicitHeight
        padding: Math.round(12 * fullRep.uiScale)
        modal: true
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onOpened: {
            if (playlistDialog.editMode !== "delete") {
                nameField.text = playlistDialog.editTitle;
                nameField.selectAll();
                nameField.forceActiveFocus();
            } else {
                acceptBtn.forceActiveFocus();
            }
        }
        background: Rectangle {
            radius: fullRep.menuRadius
            color: fullRep.menuBg
            border.width: 1
            border.color: fullRep.menuBorder
        }
        contentItem: ColumnLayout {
            spacing: Math.round(7 * fullRep.uiScale)

            QQC2.Label {
                Layout.fillWidth: true
                text: playlistDialog.editMode === "create" ? "Новый плейлист"
                    : (playlistDialog.editMode === "rename" ? "Переименовать плейлист" : "Удалить плейлист?")
                color: fullRep.menuText
                font.family: fullRep.fontFamily
                font.weight: Font.DemiBold
                font.pixelSize: fullRep.fontTitlePx
            }

            QQC2.Label {
                Layout.fillWidth: true
                visible: playlistDialog.editMode === "delete"
                wrapMode: Text.WordWrap
                text: "«" + playlistDialog.editTitle + "» — это действие нельзя отменить."
                color: fullRep.menuSubText
                font.family: fullRep.fontFamily
                font.pixelSize: fullRep.fontBodyPx
            }

            QQC2.TextField {
                id: nameField
                Layout.fillWidth: true
                visible: playlistDialog.editMode !== "delete"
                placeholderText: "Название плейлиста"
                color: fullRep.menuText
                font.family: fullRep.fontFamily
                font.pixelSize: fullRep.fontBodyPx
                selectByMouse: true
                onAccepted: acceptBtn.clicked()
                background: Rectangle {
                    radius: Math.round(8 * fullRep.uiScale)
                    color: Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.06)
                    border.width: 1
                    border.color: fullRep.menuBorder
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(6 * fullRep.uiScale)
                Item { Layout.fillWidth: true }
                QQC2.Button {
                    flat: true
                    text: "Отмена"
                    font.family: fullRep.fontFamily
                    font.weight: Font.Medium
                    font.pixelSize: fullRep.fontCalloutPx
                    onClicked: playlistDialog.close()
                }
                QQC2.Button {
                    id: acceptBtn
                    text: playlistDialog.editMode === "create" ? "Создать"
                        : (playlistDialog.editMode === "rename" ? "Сохранить" : "Удалить")
                    enabled: playlistDialog.editMode === "delete" || nameField.text.trim().length > 0
                    font.family: fullRep.fontFamily
                    font.weight: Font.Medium
                    font.pixelSize: fullRep.fontCalloutPx
                    onClicked: {
                        if (playlistDialog.editMode === "create") {
                            fullRep.rootItem.sendAction("playlist_create", fullRep.playlistArg(nameField.text));
                        } else if (playlistDialog.editMode === "rename") {
                            fullRep.rootItem.sendAction("playlist_rename", fullRep.playlistArg(playlistDialog.editKind + "::" + nameField.text.trim()));
                            fullRep.rootItem.collectionTitle = nameField.text.trim();
                        } else {
                            if (fullRep.activeStationId === "collection:" + playlistDialog.editKind) {
                                fullRep.activeStationId = "user:onyourwave";
                            }
                            fullRep.rootItem.sendAction("playlist_delete", fullRep.playlistArg(playlistDialog.editKind));
                        }
                        playlistDialog.close();
                    }
                }
            }
        }
    }

    // Collection Track List Popup (replaces cramped inline overlay)
    QQC2.Popup {
        id: collectionPopup
        visible: fullRep.rootItem.collectionDrawerOpen
        parent: fullRep
        property real desiredX: Math.round((fullRep.width - width) / 2)
        property real desiredY: -height - Math.round(10 * fullRep.uiScale)
        property point fittedPos: fullRep.popupFittedPos(fullRep, desiredX, desiredY,
                                                           fullRep.height + Math.round(10 * fullRep.uiScale),
                                                           width, height)
        x: fittedPos.x
        y: fittedPos.y
        width: fullRep.popupFitWidth(fullRep, fullRep.collectionMenuWidth())
        height: Math.round(Kirigami.Units.gridUnit * 17 * fullRep.uiScale)
        padding: Math.round(12 * fullRep.uiScale)
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onClosed: fullRep.rootItem.collectionDrawerOpen = false
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 }
            NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: 140; easing.type: Easing.OutCubic }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 90 }
        }

        background: Rectangle {
            radius: fullRep.menuRadius
            color: fullRep.menuBg
            border.width: 1
            border.color: fullRep.menuBorder
            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(0, parent.radius - 1)
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.06)
            }
        }

        contentItem: ColumnLayout {
            spacing: Math.round(7 * fullRep.uiScale)

            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(7 * fullRep.uiScale)

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: fullRep.drawerTitle
                        color: fullRep.menuText
                        font.family: fullRep.fontFamily
                        font.weight: Font.DemiBold
                        font.pixelSize: fullRep.fontTitlePx
                        elide: Text.ElideRight
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        visible: fullRep.rootItem.collectionTracks.length > 0
                        text: fullRep.rootItem.collectionTracks.length + " треков"
                        color: fullRep.menuSubText
                        font.family: fullRep.fontFamily
                        font.pixelSize: fullRep.fontCaptionPx
                        elide: Text.ElideRight
                    }
                }

                QQC2.Button {
                    text: "Слушать"
                    icon.name: "media-playback-start"
                    visible: fullRep.rootItem.collectionTracks.length > 0
                    font.family: fullRep.fontFamily
                    font.weight: Font.Medium
                    font.pixelSize: fullRep.fontCalloutPx
                    onClicked: {
                        fullRep.rootItem.collectionDrawerOpen = false;
                        fullRep.rootItem.sendAction("collection_play_at", 0);
                    }
                }

                QQC2.ToolButton {
                    icon.name: "list-add"
                    visible: fullRep.managingUserPlaylist && fullRep.rootItem.hasToken
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Добавить текущий трек"
                    onClicked: fullRep.rootItem.sendAction("playlist_add_track", fullRep.playlistArg(fullRep.activeStationId.replace("collection:", "")))
                }

                QQC2.ToolButton {
                    icon.name: "window-close"
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: "Закрыть"
                    onClicked: fullRep.rootItem.collectionDrawerOpen = false
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: fullRep.menuSeparator
            }

            QQC2.ScrollView {
                id: trackListScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

                ListView {
                    width: trackListScroll.availableWidth
                    model: fullRep.rootItem.collectionTracks
                    spacing: Math.round(3 * fullRep.uiScale)

                    QQC2.Label {
                        anchors.centerIn: parent
                        width: parent.width * 0.85
                        visible: fullRep.rootItem.collectionTracks.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        color: fullRep.menuSubText
                        font.family: fullRep.fontFamily
                        font.pixelSize: fullRep.fontCalloutPx
                        text: fullRep.rootItem.hasToken
                            ? "Список пуст"
                            : "Для загрузки «Мне нравится» и плейлистов укажите OAuth-токен в настройках (⚙)"
                    }

                    delegate: QQC2.ItemDelegate {
                        id: trackItem
                        required property var modelData
                        required property int index

                        width: ListView.view.width
                        height: Math.round(Kirigami.Units.gridUnit * 2.3 * fullRep.uiScale)
                        onClicked: {
                            fullRep.rootItem.collectionDrawerOpen = false;
                            fullRep.rootItem.sendAction("collection_play_at", index);
                        }
                        background: Rectangle {
                            radius: Math.round(10 * fullRep.uiScale)
                            color: parent.down ? fullRep.menuActive : (parent.hovered || parent.highlighted ? fullRep.menuHover : "transparent")
                        }
                        contentItem: RowLayout {
                            spacing: Math.round(7 * fullRep.uiScale)

                            Rectangle {
                                readonly property real sz: Math.round(Kirigami.Units.gridUnit * 2 * fullRep.uiScale)
                                Layout.preferredWidth: sz
                                Layout.preferredHeight: sz
                                radius: Math.round(8 * fullRep.uiScale)
                                color: Qt.rgba(fullRep.menuText.r, fullRep.menuText.g, fullRep.menuText.b, 0.08)
                                clip: true

                                Image {
                                    anchors.fill: parent
                                    source: modelData.artUrl || ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: modelData.title || "Без названия"
                                    color: fullRep.menuText
                                    font.family: fullRep.fontFamily
                                    font.weight: Font.Medium
                                    font.pixelSize: fullRep.fontBodyPx
                                    elide: Text.ElideRight
                                }

                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: modelData.artist || ""
                                    color: fullRep.menuSubText
                                    font.family: fullRep.fontFamily
                                    font.pixelSize: fullRep.fontCaptionPx
                                    elide: Text.ElideRight
                                }
                            }

                            QQC2.Label {
                                text: fullRep.rootItem.formatTime((modelData.durationMs || 0) * 1000)
                                color: fullRep.menuSubText
                                font.family: fullRep.fontFamily
                                font.pixelSize: fullRep.fontCaptionPx
                            }

                            QQC2.ToolButton {
                                id: removeTrackBtn
                                visible: fullRep.managingUserPlaylist && fullRep.rootItem.hasToken
                                icon.name: "edit-delete"
                                implicitWidth: Math.round(Kirigami.Units.gridUnit * 1.3 * fullRep.uiScale)
                                implicitHeight: implicitWidth
                                padding: 0
                                z: 2
                                opacity: removeTrackBtn.hovered || trackItem.hovered ? 1 : 0.5
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: "Удалить трек из плейлиста"
                                onClicked: fullRep.rootItem.sendAction("playlist_remove_track", index)
                            }
                        }
                    }
                }
            }
        }
    }

}
