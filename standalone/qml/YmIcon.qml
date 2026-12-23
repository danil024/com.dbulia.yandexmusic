import QtQuick
import QtQuick.Controls as QQC2

// Кроссплатформенная замена Kirigami.Icon для standalone-оболочки.
Item {
    id: root
    property string source: ""
    property color color: "#ffffff"
    implicitWidth: 18
    implicitHeight: 18

    readonly property string glyph: {
        var s = String(root.source || "");
        if (s.indexOf("checkmark") >= 0) return "✓";
        if (s.indexOf("favorite") >= 0) return "♥";
        if (s.indexOf("folder") >= 0) return "▸";
        if (s.indexOf("album-cover") >= 0) return "♪";
        if (s.indexOf("list-add") >= 0) return "+";
        if (s.indexOf("edit-delete") >= 0) return "✕";
        return "•";
    }

    QQC2.Label {
        anchors.centerIn: parent
        text: root.glyph
        color: root.color
        font.family: ym.fontFamily
        font.pixelSize: Math.max(10, Math.round(Math.min(root.width > 0 ? root.width : 18, root.height > 0 ? root.height : 18) * 0.72))
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
