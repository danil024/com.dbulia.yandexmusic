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

    PlayerView {
        id: player
        anchors.fill: parent
        rootItem: backend
    }

    SettingsDialog {
        id: settingsDialog
    }

    Connections {
        target: backend
        function onSettingsRequested() {
            settingsDialog.open();
        }
    }
}
