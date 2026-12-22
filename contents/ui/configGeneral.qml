import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as Plasma5Support

KCM.SimpleKCM {
    id: cfgPage

    property alias cfg_showTitle: showTitleCheck.checked
    property alias cfg_title: titleField.text
    property alias cfg_showCover: showCoverCheck.checked
    property alias cfg_showAlbum: showAlbumCheck.checked
    property alias cfg_showProgress: showProgressCheck.checked
    property alias cfg_showVolume: showVolumeCheck.checked
    property alias cfg_showMoodWheel: showMoodWheelCheck.checked
    property alias cfg_showSidebar: showSidebarCheck.checked
    property alias cfg_yandexToken: tokenField.text
    property alias cfg_downloadDir: downloadDirField.text
    property alias cfg_autoScale: autoScaleCheck.checked
    property alias cfg_manualScale: manualScaleSpin.value
    property alias cfg_accentColor: accentField.text
    property alias cfg_wheelApplyDelayMs: wheelDelaySpin.value
    property alias cfg_sleepTimeoutMin: sleepTimeoutSpin.value

    property int clipWatchTicks: 0
    property string authStatusText: ""
    property color authStatusColor: Kirigami.Theme.textColor

    readonly property string scriptPath: Qt.resolvedUrl("../scripts/ymusic.py").toString().replace(/^file:\/\//, "")
    readonly property string oauthUrl: "https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d"

    function extractToken(raw) {
        if (!raw) return "";
        var s = raw.trim();
        var m = s.match(/access_token=([^&\s#]+)/);
        if (m && m[1]) return m[1];
        var m2 = s.match(/OAuth\s+([A-Za-z0-9_.-]+)/i);
        if (m2 && m2[1]) return m2[1];
        var m3 = s.match(/\b(y0_[A-Za-z0-9_-]{16,})\b/);
        if (m3 && m3[1]) return m3[1];
        return "";
    }

    function applyParsedInput(raw) {
        var tok = extractToken(raw);
        if (tok.length > 0) {
            if (tokenField.text !== tok) {
                tokenField.text = tok;
            }
            authStatusText = "Токен распознан — проверяю…";
            authStatusColor = Kirigami.Theme.neutralTextColor;
            verifyToken(tok);
            return true;
        }
        return false;
    }

    function verifyToken(tok) {
        var clean = (tok || "").trim().replace(/"/g, "");
        if (!clean) {
            authStatusText = "Токен не задан";
            authStatusColor = Kirigami.Theme.disabledTextColor;
            return;
        }
        var cmd = "python3 \"" + scriptPath + "\" --action check_token --token \"" + clean + "\"";
        execSource.connectSource(cmd);
    }

    Plasma5Support.DataSource {
        id: execSource
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            var stdout = data["stdout"] || "";
            execSource.disconnectSource(sourceName);
            if (stdout.trim().length > 0 && sourceName.indexOf("check_token") !== -1) {
                try {
                    var res = JSON.parse(stdout);
                    if (res.ok) {
                        cfgPage.authStatusText = "Авторизован: " + res.login;
                        cfgPage.authStatusColor = Kirigami.Theme.positiveTextColor;
                    } else {
                        cfgPage.authStatusText = res.error || "Ошибка токена";
                        cfgPage.authStatusColor = Kirigami.Theme.negativeTextColor;
                    }
                } catch (e) {
                }
            }
        }
    }

    TextEdit {
        id: clipHelper
        visible: false
    }

    Timer {
        id: clipWatchTimer
        interval: 1000
        repeat: true
        running: cfgPage.clipWatchTicks > 0
        onTriggered: {
            cfgPage.clipWatchTicks -= 1;
            clipHelper.text = "";
            clipHelper.paste();
            if (cfgPage.applyParsedInput(clipHelper.text)) {
                cfgPage.clipWatchTicks = 0;
            }
        }
    }

    ColorDialog {
        id: colorDialog
        title: "Выбор акцентного цвета"
        onAccepted: accentField.text = selectedColor.toString()
    }

    Kirigami.FormLayout {
        QQC2.CheckBox {
            id: showTitleCheck
            Kirigami.FormData.label: "Заголовок:"
            text: "Показывать заголовок виджета"
        }

        QQC2.TextField {
            id: titleField
            enabled: showTitleCheck.checked
            placeholderText: "Яндекс Музыка"
        }

        QQC2.CheckBox {
            id: showCoverCheck
            Kirigami.FormData.label: "Отображение:"
            text: "Показывать обложку трека"
        }

        QQC2.CheckBox {
            id: showAlbumCheck
            text: "Показывать название альбома"
        }

        QQC2.CheckBox {
            id: showProgressCheck
            text: "Показывать шкалу времени"
        }

        QQC2.CheckBox {
            id: showVolumeCheck
            text: "Показывать регулятор громкости"
        }

        QQC2.CheckBox {
            id: showMoodWheelCheck
            text: "Показывать выбор волны"
        }

        QQC2.CheckBox {
            id: showSidebarCheck
            text: "Показывать боковую панель волн и «В стиле»"
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: "Авторизация Яндекс Музыки"
        }

        RowLayout {
            Kirigami.FormData.label: "Быстрый вход:"
            spacing: Kirigami.Units.smallSpacing

            QQC2.Button {
                text: "Войти через Яндекс"
                icon.name: "internet-web-browser"
                onClicked: {
                    execSource.connectSource("python3 \"" + cfgPage.scriptPath + "\" --action open_url --value \"" + cfgPage.oauthUrl + "\"");
                    cfgPage.clipWatchTicks = 90;
                    cfgPage.authStatusText = "Разрешите доступ в браузере и скопируйте ссылку из адресной строки (Ctrl+L, Ctrl+C)";
                    cfgPage.authStatusColor = Kirigami.Theme.neutralTextColor;
                }
            }

            QQC2.Button {
                text: "Вставить из буфера"
                icon.name: "edit-paste"
                onClicked: {
                    clipHelper.text = "";
                    clipHelper.paste();
                    if (!cfgPage.applyParsedInput(clipHelper.text)) {
                        cfgPage.authStatusText = "В буфере не найдена ссылка или токен y0_…";
                        cfgPage.authStatusColor = Kirigami.Theme.negativeTextColor;
                    }
                }
            }

            QQC2.Button {
                text: "Проверить"
                icon.name: "checkmark"
                onClicked: cfgPage.verifyToken(tokenField.text)
            }
        }

        QQC2.TextField {
            id: tokenField
            Kirigami.FormData.label: "OAuth-токен:"
            echoMode: TextInput.Password
            placeholderText: "Вставьте токен y0_... или всю ссылку целиком"
            Layout.fillWidth: true
            onTextChanged: {
                var extracted = cfgPage.extractToken(text);
                if (extracted.length > 0 && extracted !== text) {
                    text = extracted;
                    cfgPage.verifyToken(extracted);
                }
            }
        }

        QQC2.Label {
            visible: cfgPage.authStatusText.length > 0
            text: cfgPage.authStatusText
            color: cfgPage.authStatusColor
            font: Kirigami.Theme.smallFont
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }

        QQC2.TextField {
            id: downloadDirField
            Kirigami.FormData.label: "Папка загрузки:"
            placeholderText: "~/Music/YandexMusic"
            Layout.fillWidth: true
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: "Оформление"
        }

        QQC2.CheckBox {
            id: autoScaleCheck
            Kirigami.FormData.label: "Масштаб:"
            text: "Автоматически под размер виджета"
        }

        QQC2.SpinBox {
            id: manualScaleSpin
            Kirigami.FormData.label: "Ручной масштаб (%):"
            enabled: !autoScaleCheck.checked
            from: 60
            to: 300
            stepSize: 10
        }

        RowLayout {
            Kirigami.FormData.label: "Акцентный цвет:"
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                implicitWidth: Kirigami.Units.gridUnit * 2
                implicitHeight: accentField.implicitHeight
                onClicked: {
                    colorDialog.selectedColor = accentField.text;
                    colorDialog.open();
                }
                background: Rectangle {
                    color: accentField.text
                    radius: 4
                    border.width: 1
                    border.color: Kirigami.Theme.disabledTextColor
                }
            }
            QQC2.TextField {
                id: accentField
                implicitWidth: Kirigami.Units.gridUnit * 7
            }
        }

        RowLayout {
            Kirigami.FormData.label: "Задержка колёсика:"
            spacing: Kirigami.Units.smallSpacing

            QQC2.SpinBox {
                id: wheelDelaySpin
                from: 300
                to: 5000
                stepSize: 100
                value: 1500
                textFromValue: function(v) { return (v / 1000).toFixed(1) + " с"; }
                valueFromText: function(t) {
                    var n = parseFloat(String(t).replace(",", ".").replace(/[^0-9.]/g, ""));
                    return isNaN(n) ? 1500 : Math.round(n * 1000);
                }
            }

            QQC2.Label {
                text: "применить выбор после паузы"
                color: Kirigami.Theme.disabledTextColor
                font: Kirigami.Theme.smallFont
            }
        }

        RowLayout {
            Kirigami.FormData.label: "Таймер сна:"
            spacing: Kirigami.Units.smallSpacing

            QQC2.SpinBox {
                id: sleepTimeoutSpin
                from: 1
                to: 240
                stepSize: 5
                value: 40
                textFromValue: function(v) { return v + " мин"; }
                valueFromText: function(t) {
                    var n = parseInt(String(t).replace(/[^0-9]/g, ""), 10);
                    return isNaN(n) ? 40 : n;
                }
            }

            QQC2.Label {
                text: "пауза при неактивности виджета"
                color: Kirigami.Theme.disabledTextColor
                font: Kirigami.Theme.smallFont
            }
        }
    }
}
