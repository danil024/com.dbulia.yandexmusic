import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami

Item {
    id: fullRep

    required property var rootItem
    property int reloadSeq: 0
    property string activeWaveTitle: ""
    property string activeStationId: "user:onyourwave"
    property string drawerTitle: "Мне нравится"
    property int waveMenuTab: 0
    property double lastPrevClickMs: 0

    Layout.minimumWidth: Kirigami.Units.gridUnit * 16
    Layout.minimumHeight: Kirigami.Units.gridUnit * 4.5
    Layout.preferredWidth: Kirigami.Units.gridUnit * 38
    Layout.preferredHeight: Kirigami.Units.gridUnit * 6.2

    readonly property bool autoScale: Plasmoid.configuration.autoScale ?? true
    readonly property real uiScale: autoScale
        ? Math.max(0.75, Math.min(2.0, width / (Kirigami.Units.gridUnit * 40)))
        : Math.max(0.6, Math.min(2.2, (Plasmoid.configuration.manualScale ?? 100) / 100.0))

    readonly property color accent: "#f5b841"
    readonly property color waveColor: fullRep.rootItem.moods[fullRep.rootItem.moodIndex].color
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

    function togglePlayPause() {
        if (fullRep.rootItem.playbackStatus === "Playing") {
            fullRep.rootItem.sendAction("pause");
        } else {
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

    function updateVolumePopupState() {
        if (volBtnHover.hovered || volPopupHover.hovered || volDragMouse.pressed) {
            volCloseTimer.stop();
            if (!volPopup.opened) {
                volPopup.open();
            }
        } else {
            volCloseTimer.restart();
        }
    }

    Timer {
        id: volCloseTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!volBtnHover.hovered && !volPopupHover.hovered && !volDragMouse.pressed) {
                volPopup.close();
            }
        }
    }

    // Centered Horizontal Pill Frame (always keeps sleek Minimalist Strip+ proportions)
    Item {
        id: pillFrame
        width: parent.width
        height: Math.min(parent.height, Math.round(Kirigami.Units.gridUnit * 6.4 * fullRep.uiScale))
        anchors.centerIn: parent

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
                font.weight: Font.Bold
                font.pixelSize: Math.max(12, Math.round(Kirigami.Theme.defaultFont.pixelSize * 1.15 * fullRep.uiScale))
                elide: Text.ElideRight
            }

            QQC2.Label {
                Layout.fillWidth: true
                text: fullRep.rootItem.statusMsg.length > 0
                    ? fullRep.rootItem.statusMsg
                    : (fullRep.rootItem.playerActive
                        ? (fullRep.rootItem.trackArtist || "Нажмите ▶ или выберите волну")
                        : "Укажите OAuth-токен в настройках")
                color: fullRep.rootItem.statusMsg.length > 0 ? fullRep.accent : "#a6a6ae"
                font.weight: Font.Medium
                font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.98 * fullRep.uiScale))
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
                    font.pixelSize: Math.max(9, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.82 * fullRep.uiScale))
                }
                Item { Layout.fillWidth: true }
                QQC2.Label {
                    text: fullRep.rootItem.formatTime(fullRep.rootItem.lengthUs)
                    color: "#8e8e95"
                    font.pixelSize: Math.max(9, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.82 * fullRep.uiScale))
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
                        color: (volBtnHover.hovered || volPopup.opened) ? "#24ffffff" : "transparent"
                    }

                    HoverHandler {
                        id: volBtnHover
                        onHoveredChanged: fullRep.updateVolumePopupState()
                    }

                    WheelHandler {
                        onWheel: (event) => {
                            var step = event.angleDelta.y > 0 ? 0.05 : -0.05;
                            var v = Math.max(0, Math.min(1, fullRep.rootItem.volume + step));
                            fullRep.rootItem.volume = v;
                            fullRep.rootItem.sendAction("volume", v.toFixed(2));
                        }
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

                    // Compact vertical volume bar popup on hover
                    QQC2.Popup {
                        id: volPopup
                        parent: volBtn
                        x: Math.round((volBtn.width - width) / 2)
                        y: -height - Math.round(6 * fullRep.uiScale)
                        width: Math.round(34 * fullRep.uiScale)
                        height: Math.round(108 * fullRep.uiScale)
                        padding: 0
                        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutsideParent

                        background: Rectangle {
                            radius: width / 2
                            color: "#f21e2028"
                            border.width: 1
                            border.color: "#32ffffff"
                        }

                        contentItem: Item {
                            anchors.fill: parent

                            HoverHandler {
                                id: volPopupHover
                                onHoveredChanged: fullRep.updateVolumePopupState()
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.topMargin: Math.round(8 * fullRep.uiScale)
                                anchors.bottomMargin: Math.round(8 * fullRep.uiScale)
                                spacing: Math.round(4 * fullRep.uiScale)

                                QQC2.Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: Math.round(fullRep.rootItem.volume * 100)
                                    color: "#c8c8d0"
                                    font.pixelSize: Math.max(8, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.76 * fullRep.uiScale))
                                }

                                Item {
                                    id: vTrackArea
                                    Layout.fillHeight: true
                                    Layout.alignment: Qt.AlignHCenter
                                    width: Math.round(22 * fullRep.uiScale)

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: Math.max(4, Math.round(5 * fullRep.uiScale))
                                        height: parent.height
                                        radius: width / 2
                                        color: "#2effffff"

                                        Rectangle {
                                            anchors.bottom: parent.bottom
                                            width: parent.width
                                            height: Math.round(parent.height * Math.max(0, Math.min(1, fullRep.rootItem.volume)))
                                            radius: width / 2
                                            color: "#ffffff"
                                        }

                                        Rectangle {
                                            width: Math.round(11 * fullRep.uiScale)
                                            height: width
                                            radius: width / 2
                                            color: "#ffffff"
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            y: Math.max(0, Math.min(parent.height - height, parent.height * (1 - fullRep.rootItem.volume) - height / 2))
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

                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.48 * fullRep.uiScale)
                        implicitWidth: navLbl.implicitWidth + Math.round(18 * fullRep.uiScale)
                        padding: 0
                        onClicked: {
                            if (wavePopup.opened && fullRep.waveMenuTab === modelData.tab) {
                                wavePopup.close();
                            } else {
                                fullRep.waveMenuTab = modelData.tab;
                                if (!wavePopup.opened) {
                                    wavePopup.open();
                                }
                            }
                        }
                        background: Rectangle {
                            radius: height / 2
                            color: navChip.chipActive
                                ? Qt.rgba(fullRep.accent.r, fullRep.accent.g, fullRep.accent.b, navChip.hovered ? 0.22 : 0.14)
                                : (navChip.hovered ? "#22ffffff" : "#14ffffff")
                            border.width: 1
                            border.color: navChip.chipActive ? Qt.rgba(fullRep.accent.r, fullRep.accent.g, fullRep.accent.b, 0.85) : "#22ffffff"
                        }
                        contentItem: QQC2.Label {
                            id: navLbl
                            text: navChip.modelData.label
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: navChip.chipActive ? fullRep.accent : "#d8d8de"
                            font.weight: navChip.chipActive ? Font.DemiBold : Font.Normal
                            font.pixelSize: Math.max(9, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.86 * fullRep.uiScale))
                        }
                    }
                }
            }
        }
    }
    }

    // Wave / Moods / Artists / Collection Selector Popup
    QQC2.Popup {
        id: wavePopup
        parent: chipRow
        x: Math.round(chipRow.width - width)
        y: -height - Math.round(8 * fullRep.uiScale)
        width: Math.round(Kirigami.Units.gridUnit * 17 * fullRep.uiScale)
        height: Math.round(Kirigami.Units.gridUnit * 15 * fullRep.uiScale)
        padding: Math.round(10 * fullRep.uiScale)
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside

        background: Rectangle {
            radius: Math.round(16 * fullRep.uiScale)
            color: "#f41b1c22"
            border.width: 1
            border.color: "#2effffff"
        }

        contentItem: ColumnLayout {
            spacing: Math.round(8 * fullRep.uiScale)

            // Segmented Tabs: Волны | Настроение | Коллекция
            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(4 * fullRep.uiScale)

                Repeater {
                    model: ["Волны", "Настроение", "Коллекция"]
                    delegate: QQC2.Button {
                        required property string modelData
                        required property int index
                        Layout.fillWidth: true
                        implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.55 * fullRep.uiScale)
                        onClicked: fullRep.waveMenuTab = index
                        background: Rectangle {
                            radius: Math.round(8 * fullRep.uiScale)
                            color: fullRep.waveMenuTab === index ? "#2cffffff" : (parent.hovered ? "#18ffffff" : "transparent")
                        }
                        contentItem: QQC2.Label {
                            text: modelData
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: fullRep.waveMenuTab === index ? "#ffffff" : "#aeaeb2"
                            font.weight: fullRep.waveMenuTab === index ? Font.DemiBold : Font.Normal
                            font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.88 * fullRep.uiScale))
                        }
                    }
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
                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: Math.round(Kirigami.Units.gridUnit * 2.0 * fullRep.uiScale)
                        radius: Math.round(9 * fullRep.uiScale)
                        color: fullRep.activeStationId === modelData.station ? "#28ffffff" : (wMouse.containsMouse ? "#18ffffff" : "transparent")

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Math.round(8 * fullRep.uiScale)
                            anchors.rightMargin: Math.round(8 * fullRep.uiScale)
                            spacing: Math.round(8 * fullRep.uiScale)

                            Rectangle {
                                width: Math.round(8 * fullRep.uiScale)
                                height: width
                                radius: width / 2
                                color: modelData.color
                            }

                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.sub.length > 0 ? (modelData.title + " · " + modelData.sub) : modelData.title
                                color: "#ffffff"
                                font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.92 * fullRep.uiScale))
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: wMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                wavePopup.close();
                                fullRep.activeStationId = modelData.station;
                                if (modelData.isArtist) {
                                    fullRep.activeWaveTitle = "В стиле: " + modelData.title;
                                    fullRep.rootItem.sendAction("in_style", "\"" + modelData.title.replace(/"/g, "") + "\"");
                                } else {
                                    fullRep.activeWaveTitle = modelData.title;
                                    fullRep.rootItem.sendAction("station", modelData.station);
                                }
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
                    width: parent.width
                    spacing: Math.round(3 * fullRep.uiScale)
                    model: fullRep.rootItem.moods
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: Math.round(Kirigami.Units.gridUnit * 2.0 * fullRep.uiScale)
                        radius: Math.round(9 * fullRep.uiScale)
                        color: fullRep.rootItem.moodIndex === index ? "#28ffffff" : (mMouse.containsMouse ? "#18ffffff" : "transparent")

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Math.round(8 * fullRep.uiScale)
                            anchors.rightMargin: Math.round(8 * fullRep.uiScale)
                            spacing: Math.round(8 * fullRep.uiScale)

                            Rectangle {
                                width: Math.round(8 * fullRep.uiScale)
                                height: width
                                radius: width / 2
                                color: modelData.color
                            }

                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: "#ffffff"
                                font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.92 * fullRep.uiScale))
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: mMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                wavePopup.close();
                                fullRep.activeWaveTitle = modelData.label;
                                fullRep.activeStationId = modelData.station;
                                fullRep.rootItem.moodIndex = index;
                                fullRep.rootItem.triggerStationSwitch();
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
                    width: parent.width
                    spacing: Math.round(3 * fullRep.uiScale)
                    model: fullRep.rootItem.collections || [{ id: "likes", title: "Мне нравится", count: 0 }]
                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: Math.round(Kirigami.Units.gridUnit * 2.0 * fullRep.uiScale)
                        radius: Math.round(9 * fullRep.uiScale)
                        color: cMouse.containsMouse ? "#18ffffff" : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Math.round(8 * fullRep.uiScale)
                            anchors.rightMargin: Math.round(8 * fullRep.uiScale)
                            spacing: Math.round(8 * fullRep.uiScale)

                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.count > 0 ? (modelData.title + " (" + modelData.count + ")") : modelData.title
                                color: "#ffffff"
                                font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.92 * fullRep.uiScale))
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: cMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                wavePopup.close();
                                fullRep.drawerTitle = modelData.title;
                                fullRep.activeWaveTitle = modelData.title;
                                fullRep.activeStationId = "collection:" + modelData.id;
                                if (!fullRep.rootItem.hasToken) {
                                    fullRep.rootItem.collectionTracks = [];
                                    fullRep.rootItem.collectionDrawerOpen = true;
                                } else {
                                    fullRep.rootItem.sendAction("collection_list", modelData.id);
                                }
                            }
                        }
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
        x: Math.round((fullRep.width - width) / 2)
        y: -height - Math.round(8 * fullRep.uiScale)
        width: Math.min(fullRep.width, Math.round(Kirigami.Units.gridUnit * 24 * fullRep.uiScale))
        height: Math.round(Kirigami.Units.gridUnit * 16 * fullRep.uiScale)
        padding: Math.round(12 * fullRep.uiScale)
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside
        onClosed: fullRep.rootItem.collectionDrawerOpen = false

        background: Rectangle {
            radius: Math.round(18 * fullRep.uiScale)
            color: "#f41b1c22"
            border.width: 1
            border.color: "#2effffff"
        }

        contentItem: ColumnLayout {
            spacing: Math.round(8 * fullRep.uiScale)

            RowLayout {
                Layout.fillWidth: true
                spacing: Math.round(8 * fullRep.uiScale)

                QQC2.Label {
                    Layout.fillWidth: true
                    text: fullRep.drawerTitle
                    color: "#ffffff"
                    font.weight: Font.Bold
                    font.pixelSize: Math.round(Kirigami.Theme.defaultFont.pixelSize * 1.1 * fullRep.uiScale)
                    elide: Text.ElideRight
                }

                QQC2.Button {
                    text: "▶ Все"
                    visible: fullRep.rootItem.collectionTracks.length > 0
                    font.pixelSize: Math.round(Kirigami.Theme.smallFont.pixelSize * fullRep.uiScale)
                    onClicked: {
                        fullRep.rootItem.collectionDrawerOpen = false;
                        fullRep.rootItem.sendAction("collection_play_at", 0);
                    }
                }

                QQC2.ToolButton {
                    text: "✕"
                    font.pixelSize: Math.round(Kirigami.Theme.defaultFont.pixelSize * fullRep.uiScale)
                    onClicked: fullRep.rootItem.collectionDrawerOpen = false
                }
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
                    spacing: Math.round(4 * fullRep.uiScale)

                    QQC2.Label {
                        anchors.centerIn: parent
                        width: parent.width * 0.85
                        visible: fullRep.rootItem.collectionTracks.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        color: "#aeaeb2"
                        font.pixelSize: Math.round(Kirigami.Theme.defaultFont.pixelSize * fullRep.uiScale)
                        text: fullRep.rootItem.hasToken
                            ? "Список пуст"
                            : "Для загрузки «Мне нравится» и плейлистов укажите OAuth-токен в настройках (⚙)"
                    }

                    delegate: Rectangle {
                        required property var modelData
                        required property int index

                        width: ListView.view.width
                        height: Math.round(Kirigami.Units.gridUnit * 2.4 * fullRep.uiScale)
                        radius: Math.round(10 * fullRep.uiScale)
                        color: trMouse.containsMouse ? "#24ffffff" : "#12ffffff"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Math.round(8 * fullRep.uiScale)
                            anchors.rightMargin: Math.round(8 * fullRep.uiScale)
                            spacing: Math.round(8 * fullRep.uiScale)

                            Rectangle {
                                readonly property real sz: Math.round(Kirigami.Units.gridUnit * 1.7 * fullRep.uiScale)
                                Layout.preferredWidth: sz
                                Layout.preferredHeight: sz
                                radius: Math.round(6 * fullRep.uiScale)
                                color: "#22ffffff"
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
                                spacing: 0

                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: modelData.title || "Без названия"
                                    color: "#ffffff"
                                    font.weight: Font.DemiBold
                                    font.pixelSize: Math.round(Kirigami.Theme.smallFont.pixelSize * 0.96 * fullRep.uiScale)
                                    elide: Text.ElideRight
                                }

                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: modelData.artist || ""
                                    color: "#aeaeb2"
                                    font.pixelSize: Math.round(Kirigami.Theme.smallFont.pixelSize * 0.85 * fullRep.uiScale)
                                    elide: Text.ElideRight
                                }
                            }

                            QQC2.Label {
                                text: fullRep.rootItem.formatTime((modelData.durationMs || 0) * 1000)
                                color: "#8e8e93"
                                font.pixelSize: Math.round(Kirigami.Theme.smallFont.pixelSize * 0.85 * fullRep.uiScale)
                            }
                        }

                        MouseArea {
                            id: trMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                fullRep.rootItem.collectionDrawerOpen = false;
                                fullRep.rootItem.sendAction("collection_play_at", index);
                            }
                        }
                    }
                }
            }
        }
    }
}
