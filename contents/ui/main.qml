import QtQuick
import QtQuick.Layouts

import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    Plasmoid.title: Plasmoid.configuration.title || "Яндекс Музыка"

    preferredRepresentation: Plasmoid.formFactor === PlasmaCore.Types.Planar ? fullRepresentation : compactRepresentation

    property bool playerActive: false
    property bool hasToken: false
    property string playbackStatus: "Stopped"
    property string trackTitle: ""
    property string trackArtist: ""
    property string trackAlbum: ""
    property string artUrl: ""
    property real lengthUs: 0
    property real positionUs: 0
    property real volume: 1.0
    property real prevVolume: 1.0
    property bool isLiked: false
    property bool isDisliked: false
    property string playMode: "sequential"
    property string stationId: ""
    property string eqPreset: "off"
    property var eqPresets: [{ id: "off", label: "Выключен" }]
    property bool eqAvailable: false
    property bool eqStatusReady: false
    property bool systemEqAvailable: false
    property string systemEqName: "Easy Effects"
    property string systemEqHint: ""
    property string statusMsg: ""
    property var recentArtists: []
    property var collections: [{ id: "likes", title: "Мне нравится", count: 0 }]
    property var collectionTracks: []
    property string collectionTitle: "Мне нравится"
    property bool collectionDrawerOpen: false
    property int moodIndex: 0
    property int reloadSeq: 0
    property var diagPending: ({})
    property bool refreshInFlight: false
    property string refreshCmd: ""
    property var actionsInFlight: ({})

    readonly property var moods: [
        { label: "Моя волна", station: "user:onyourwave", color: "#fa2d48" },
        { label: "Бодрое", station: "mood:energetic", color: "#ff9f0a" },
        { label: "Весёлое", station: "mood:happy", color: "#ffd60a" },
        { label: "Спокойное", station: "mood:calm", color: "#64d2ff" },
        { label: "Грустное", station: "mood:sad", color: "#5e5ce6" },
        { label: "Эпичное", station: "mood:epic", color: "#bf5af2" },
        { label: "Рабочее", station: "activity:work", color: "#30d158" },
        { label: "Тренировка", station: "activity:workout", color: "#ff453a" }
    ]

    readonly property string scriptPath: Qt.resolvedUrl("../scripts/ymusic.py").toString().replace(/^file:\/\//, "")

    function formatTime(us) {
        var totalSec = Math.max(0, Math.floor(us / 1000000));
        var mins = Math.floor(totalSec / 60);
        var secs = totalSec % 60;
        return mins + ":" + (secs < 10 ? "0" + secs : secs);
    }

    function runScript(args) {
        var argText = args || "";
        var actionMatch = argText.match(/--action\s+([^\s]+)/);
        var source = actionMatch ? ("action:" + actionMatch[1]) : "refresh";
        var cmd = "python3 \"" + scriptPath + "\"";
        var tok = (Plasmoid.configuration.yandexToken || "").trim().replace(/"/g, "");
        var dlDir = (Plasmoid.configuration.downloadDir || "~/Music/YandexMusic").trim().replace(/"/g, "");
        if (tok.length > 0) {
            cmd += " --token \"" + tok + "\"";
        }
        if (dlDir.length > 0) {
            cmd += " --download-dir \"" + dlDir + "\"";
        }
        if (argText) {
            cmd += " " + argText;
        }
        var pending = root.diagPending[cmd] || { source: source, ts: 0, attempts: 0, warned: false };
        pending.source = source;
        pending.ts = Date.now();
        pending.attempts += 1;
        root.diagPending[cmd] = pending;
        executable.connectSource(cmd);
        return cmd;
    }

    function refresh() {
        if (root.refreshInFlight) return;
        var cmd = root.runScript("");
        if (cmd) {
            root.refreshCmd = cmd;
            root.refreshInFlight = true;
        }
    }

    function sendAction(action, value) {
        var guarded = action !== "volume" && action !== "seek";
        if (guarded && root.actionsInFlight[action]) return;
        var args = "--action " + action;
        if (value !== undefined && value !== null) {
            args += " --value " + value;
        }
        var cmd = root.runScript(args);
        if (guarded && cmd) {
            root.actionsInFlight[action] = cmd;
        }
    }

    function showStatusMessage(text) {
        var msg = text || "";
        root.statusMsg = msg;
        if (msg.length > 0) {
            msgClearTimer.restart();
        } else {
            msgClearTimer.stop();
        }
    }

    function clearStatusMessage() {
        root.showStatusMessage("");
    }

    function triggerStationSwitch() {
        stationSwitchTimer.restart();
    }

    function reloadUi() {
        root.reloadSeq += 1;
        if (fullRepresentationItem) {
            fullRepresentationItem.reloadNow();
        }
        root.refresh();
    }

    Plasma5Support.DataSource {
        id: executable
        engine: "executable"
        connectedSources: []

        onNewData: (sourceName, data) => {
            var stdout = data["stdout"] || "";
            if (sourceName === root.refreshCmd) {
                root.refreshInFlight = false;
                root.refreshCmd = "";
            }
            for (var actKey in root.actionsInFlight) {
                if (root.actionsInFlight[actKey] === sourceName) {
                    delete root.actionsInFlight[actKey];
                }
            }
            var pending = root.diagPending[sourceName] || { source: "?", ts: 0, attempts: 0 };
            delete root.diagPending[sourceName];
            executable.disconnectSource(sourceName);
            var ok = false;

            if (stdout.trim().length > 0) {
                try {
                    var parsed = JSON.parse(stdout);
                    ok = true;
                    root.playerActive = !!parsed.active;
                    root.hasToken = !!parsed.hasToken;
                    root.playbackStatus = parsed.status || "Stopped";
                    root.trackTitle = parsed.title || "";
                    root.trackArtist = parsed.artist || "";
                    root.trackAlbum = parsed.album || "";
                    root.artUrl = parsed.artUrl || "";
                    root.lengthUs = parsed.lengthUs || 0;
                    root.positionUs = parsed.positionUs || 0;
                    if (parsed.volume !== undefined) {
                        root.volume = parsed.volume;
                    }
                    if (parsed.liked !== undefined) {
                        root.isLiked = !!parsed.liked;
                    }
                    if (parsed.disliked !== undefined) {
                        root.isDisliked = !!parsed.disliked;
                    }
                    if (parsed.playMode) {
                        root.playMode = parsed.playMode;
                    }
                    if (parsed.station !== undefined) {
                        root.stationId = parsed.station || "";
                    }
                    if (parsed.eqPreset !== undefined) {
                        root.eqPreset = parsed.eqPreset || "off";
                    }
                    if (parsed.eqPresets !== undefined) {
                        root.eqPresets = parsed.eqPresets;
                    }
                    if (parsed.eqAvailable !== undefined) {
                        root.eqAvailable = !!parsed.eqAvailable;
                    }
                    if (parsed.systemEqAvailable !== undefined) {
                        root.systemEqAvailable = !!parsed.systemEqAvailable;
                    }
                    if (parsed.systemEqName !== undefined) {
                        root.systemEqName = parsed.systemEqName || "Easy Effects";
                    }
                    if (parsed.systemEqHint !== undefined) {
                        root.systemEqHint = parsed.systemEqHint || "";
                    }
                    if (parsed.mode !== undefined || parsed.eqAvailable !== undefined) {
                        root.eqStatusReady = true;
                    }
                    if (parsed.recentArtists !== undefined) {
                        root.recentArtists = parsed.recentArtists;
                    }
                    if (parsed.collections !== undefined) {
                        root.collections = parsed.collections;
                    }
                    if (parsed.collectionTracks !== undefined) {
                        root.collectionTracks = parsed.collectionTracks;
                        if (parsed.closeCollection) {
                            root.collectionDrawerOpen = false;
                        } else {
                            root.collectionDrawerOpen = true;
                        }
                    }
                    if (parsed.collectionTitle) {
                        root.collectionTitle = parsed.collectionTitle;
                    }
                    if (parsed.message && parsed.message.length > 0) {
                        root.showStatusMessage(parsed.message);
                    }
                    if (parsed.status === "Playing" && root.statusMsg.indexOf("таймер сна") === 0) {
                        root.clearStatusMessage();
                    }
                } catch (e) {
                }
            }
        }
    }

    Timer {
        id: msgClearTimer
        interval: 4000
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    Timer {
        id: stationSwitchTimer
        interval: 250
        repeat: false
        onTriggered: root.sendAction("station", root.moods[root.moodIndex].station)
    }

    Timer {
        id: pollTimer
        interval: 2000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        id: refreshWatchdogTimer
        interval: 15000
        repeat: false
        running: root.refreshInFlight
        onTriggered: {
            if (root.refreshInFlight && root.refreshCmd.length > 0) {
                console.log("ymusic diag refresh TIMEOUT");
                executable.disconnectSource(root.refreshCmd);
                delete root.diagPending[root.refreshCmd];
                root.refreshInFlight = false;
                root.refreshCmd = "";
            }
        }
    }

    Timer {
        id: diagWatchdogTimer
        interval: 2000
        running: true
        repeat: true
        onTriggered: {
            var now = Date.now();
            for (var key in root.diagPending) {
                var p = root.diagPending[key];
                if (!p.warned && p.ts && now - p.ts > 10000) {
                    p.warned = true;
                    console.log("ymusic diag TIMEOUT source=" + p.source + " age_ms=" + (now - p.ts) + " attempts=" + p.attempts);
                }
                if (p.ts && now - p.ts > 120000) {
                    for (var actKey in root.actionsInFlight) {
                        if (root.actionsInFlight[actKey] === key) {
                            delete root.actionsInFlight[actKey];
                        }
                    }
                }
            }
        }
    }

    Timer {
        id: tickTimer
        interval: 1000
        running: root.playerActive && root.playbackStatus === "Playing" && root.lengthUs > 0
        repeat: true
        onTriggered: {
            if (root.positionUs + 1000000 < root.lengthUs) {
                root.positionUs += 1000000;
            } else {
                root.positionUs = root.lengthUs;
                root.refresh();
            }
        }
    }

    toolTipMainText: root.playerActive && root.trackTitle ? root.trackTitle : root.Plasmoid.title
    toolTipSubText: root.playerActive && root.trackArtist ? root.trackArtist : "Яндекс Музыка"

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "Обновить плазмоид"
            icon.name: "view-refresh"
            onTriggered: root.reloadUi()
        },
        PlasmaCore.Action {
            text: "Открыть Яндекс Музыку"
            icon.name: "internet-web-browser"
            onTriggered: root.sendAction("open")
        }
    ]

    compactRepresentation: MouseArea {
        implicitWidth: Kirigami.Units.iconSizes.medium
        implicitHeight: Kirigami.Units.iconSizes.medium
        onClicked: root.expanded = !root.expanded

        Kirigami.Icon {
            anchors.fill: parent
            source: root.playbackStatus === "Playing" ? "media-playback-start" : "multimedia-player"
        }
    }

    fullRepresentation: Item {
        id: viewHolder
        Layout.minimumWidth: Kirigami.Units.gridUnit * 16
        Layout.minimumHeight: Kirigami.Units.gridUnit * 4.5
        Layout.preferredWidth: Kirigami.Units.gridUnit * 38
        Layout.preferredHeight: Kirigami.Units.gridUnit * 6.2

        function reloadNow() {
            viewLoader.setSource(Qt.resolvedUrl("PlayerView.qml") + "?v=" + root.reloadSeq, {
                "rootItem": root,
                "reloadSeq": root.reloadSeq
            });
        }

        Loader {
            id: viewLoader
            anchors.fill: parent
            Component.onCompleted: viewHolder.reloadNow()
        }
    }
}
