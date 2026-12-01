import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

Rectangle {
    id: drumRoot

    property var moods: []
    property int currentIndex: 0
    property real uiScale: 1.0

    signal moodSelected(int index)

    Layout.fillWidth: true
    implicitHeight: Math.round(Kirigami.Units.gridUnit * 2.8 * uiScale)
    radius: Math.round(16 * uiScale)
    color: "#18ffffff"
    border.width: 1
    border.color: "#22ffffff"
    clip: true

    property real visualPos: currentIndex
    property bool isDragging: false

    onCurrentIndexChanged: {
        if (!isDragging) {
            visualPos = currentIndex;
        }
    }

    Behavior on visualPos {
        enabled: !drumRoot.isDragging
        NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
    }

    readonly property int displayIndex: {
        var len = moods.length;
        if (len === 0) return 0;
        return ((Math.round(visualPos) % len) + len) % len;
    }

    MouseArea {
        id: dragArea
        anchors.fill: parent
        cursorShape: drumRoot.isDragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        preventStealing: true

        property real startX: 0
        property real startPos: 0
        property bool moved: false

        onPressed: (mouse) => {
            startX = mouse.x;
            startPos = drumRoot.visualPos;
            moved = false;
            drumRoot.isDragging = true;
        }

        onPositionChanged: (mouse) => {
            if (!pressed) return;
            var dx = mouse.x - startX;
            if (Math.abs(dx) > 4) moved = true;
            var stepPx = Math.max(50, Math.round(Kirigami.Units.gridUnit * 6.0 * drumRoot.uiScale));
            drumRoot.visualPos = startPos - (dx / stepPx);
        }

        onReleased: {
            drumRoot.isDragging = false;
            var len = drumRoot.moods.length;
            if (len === 0) return;
            var snapped = ((Math.round(drumRoot.visualPos) % len) + len) % len;
            drumRoot.visualPos = snapped;
            if (moved && snapped !== drumRoot.currentIndex) {
                drumRoot.moodSelected(snapped);
            }
        }

        onCanceled: {
            drumRoot.isDragging = false;
            drumRoot.visualPos = drumRoot.currentIndex;
        }

        onWheel: (wheel) => {
            var len = drumRoot.moods.length;
            if (len === 0) return;
            var nextIdx = drumRoot.currentIndex;
            if (wheel.angleDelta.y > 0) {
                nextIdx = (nextIdx + 1) % len;
            } else if (wheel.angleDelta.y < 0) {
                nextIdx = (nextIdx - 1 + len) % len;
            }
            if (nextIdx !== drumRoot.currentIndex) {
                drumRoot.moodSelected(nextIdx);
            }
        }
    }

    Repeater {
        model: drumRoot.moods.length

        delegate: Rectangle {
            id: moodItem
            required property int index

            readonly property int total: drumRoot.moods.length
            readonly property real diff: {
                var d = index - drumRoot.visualPos;
                d = ((d % total) + total) % total;
                if (d > total / 2) d -= total;
                return d;
            }
            readonly property bool isCenter: Math.abs(diff) < 0.45
            readonly property real itemW: Math.round(Kirigami.Units.gridUnit * 5.8 * drumRoot.uiScale)
            readonly property real itemH: Math.round(Kirigami.Units.gridUnit * 1.95 * drumRoot.uiScale)
            readonly property real stepX: itemW + Math.round(4 * drumRoot.uiScale)
            readonly property real cx: (drumRoot.width - itemW) / 2
            readonly property real baseY: (drumRoot.height - itemH) / 2

            visible: Math.abs(diff) <= 3.2
            width: itemW
            height: itemH
            x: Math.round(cx + diff * stepX)
            y: Math.round(baseY)
            opacity: isCenter ? 1.0 : Math.max(0.45, 0.85 - Math.abs(diff) * 0.16)
            z: Math.round(20 - Math.abs(diff) * 2)
            radius: Math.round(11 * drumRoot.uiScale)
            color: isCenter ? "#34ffffff" : (itemMouse.containsMouse ? "#1effffff" : "transparent")
            border.width: isCenter ? 1 : 0
            border.color: "#44ffffff"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Math.round(8 * drumRoot.uiScale)
                anchors.rightMargin: Math.round(8 * drumRoot.uiScale)
                spacing: Math.round(6 * drumRoot.uiScale)

                Rectangle {
                    width: Math.round(8 * drumRoot.uiScale)
                    height: width
                    radius: width / 2
                    color: drumRoot.moods[index].color
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    text: drumRoot.moods[index].label
                    color: isCenter ? "#ffffff" : "#d0d0d5"
                    font.weight: isCenter ? Font.DemiBold : Font.Normal
                    font.pixelSize: Math.max(10, Math.round(Kirigami.Theme.smallFont.pixelSize * 0.94 * drumRoot.uiScale))
                    elide: Text.ElideRight
                }
            }

            MouseArea {
                id: itemMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: drumRoot.moodSelected(index)
            }
        }
    }
}
