import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

QQC2.ApplicationWindow {
    id: win
    visible: true
    width: 900
    height: 168
    minimumWidth: 520
    minimumHeight: 96
    title: "Яндекс Музыка"
    color: "#111116"
    flags: Qt.Window
        | (ym.config.frameless ? Qt.FramelessWindowHint : 0)
        | (ym.config.alwaysOnTop ? Qt.WindowStaysOnTopHint : 0)

    PlayerView {
        id: player
        anchors.fill: parent
        rootItem: backend
    }

    SettingsDialog {
        id: settingsDialog
    }

    DragHandler {
        id: windowDrag
        enabled: !!ym.config.frameless
        target: null
        onActiveChanged: {
            if (active && ym.config.frameless && typeof win.startSystemMove === "function")
                win.startSystemMove();
        }
    }

    QQC2.ToolButton {
        visible: !!ym.config.frameless
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: 6
        implicitWidth: 24
        implicitHeight: 24
        padding: 0
        z: 500
        text: "✕"
        onClicked: Qt.quit()
        background: Rectangle {
            radius: width / 2
            color: parent.hovered ? "#33ffffff" : "#22000000"
        }
        contentItem: QQC2.Label {
            text: parent.text
            color: "#ffffff"
            font.pixelSize: 12
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.text: "Закрыть"
    }

    Connections {
        target: backend
        function onSettingsRequested() {
            win.visible = true;
            win.raise();
            settingsDialog.open();
        }
        function onToggleWindowRequested() {
            win.visible = !win.visible;
            if (win.visible)
                win.raise();
        }
        function onQuitRequested() {
            Qt.quit();
        }
    }
}
