import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

QQC2.Dialog {
    id: dlg
    title: "Настройки Яндекс Музыки"
    modal: true
    width: Math.min(560, Math.max(340, parent ? parent.width - 48 : 560))
    height: Math.min(620, Math.max(360, parent ? parent.height - 48 : 560))
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: parent ? Math.round((parent.height - height) / 2) : 0
    closePolicy: QQC2.Popup.CloseOnEscape
    onAboutToShow: loadValues()

    function loadValues() {
        tokenField.text = String(ym.config.yandexToken || "");
        downloadDirField.text = String(ym.config.downloadDir || "~/Music/YandexMusic");
        showTitleCheck.checked = !!ym.config.showTitle;
        showCoverCheck.checked = !!ym.config.showCover;
        showProgressCheck.checked = !!ym.config.showProgress;
        showVolumeCheck.checked = !!ym.config.showVolume;
        autoScaleCheck.checked = !!ym.config.autoScale;
        manualScaleSpin.value = Math.round(Number(ym.config.manualScale) || 100);
        accentField.text = String(ym.config.accentColor || "#fa2d48");
        wheelDelaySpin.value = Math.round(Number(ym.config.wheelApplyDelayMs) || 1500);
        sleepTimeoutSpin.value = Math.round(Number(ym.config.sleepTimeoutMin) || 40);
        framelessCheck.checked = !!ym.config.frameless;
        alwaysOnTopCheck.checked = !!ym.config.alwaysOnTop;
    }

    function extractToken(raw) {
        var s = String(raw || "").trim();
        if (!s) return "";
        var m = s.match(/access_token=([^&\s#]+)/);
        if (m && m[1]) {
            try { return decodeURIComponent(m[1]); } catch (e) { return m[1]; }
        }
        var m2 = s.match(/OAuth\s+([A-Za-z0-9_.-]+)/i);
        if (m2 && m2[1]) return m2[1];
        var m3 = s.match(/\b(y0_[A-Za-z0-9_-]{16,})\b/);
        if (m3 && m3[1]) return m3[1];
        return s;
    }

    function saveValues() {
        ym.config.yandexToken = extractToken(tokenField.text);
        ym.config.downloadDir = downloadDirField.text.trim() || "~/Music/YandexMusic";
        ym.config.showTitle = showTitleCheck.checked;
        ym.config.showCover = showCoverCheck.checked;
        ym.config.showProgress = showProgressCheck.checked;
        ym.config.showVolume = showVolumeCheck.checked;
        ym.config.autoScale = autoScaleCheck.checked;
        ym.config.manualScale = Math.round(manualScaleSpin.value);
        ym.config.accentColor = accentField.text.trim() || "#fa2d48";
        ym.config.wheelApplyDelayMs = Math.round(wheelDelaySpin.value);
        ym.config.sleepTimeoutMin = Math.round(sleepTimeoutSpin.value);
        ym.config.frameless = framelessCheck.checked;
        ym.config.alwaysOnTop = alwaysOnTopCheck.checked;
        ym.config.save();
        dlg.close();
    }

    contentItem: ColumnLayout {
        spacing: 10

        QQC2.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth

            ColumnLayout {
                width: parent.width
                spacing: 8

                QQC2.Label {
                    text: "Авторизация"
                    font.bold: true
                    font.pixelSize: 15
                }
                QQC2.TextField {
                    id: tokenField
                    Layout.fillWidth: true
                    echoMode: TextInput.Password
                    placeholderText: "OAuth-токен y0_... или ссылка целиком"
                    selectByMouse: true
                }
                QQC2.Button {
                    text: "Открыть страницу входа Яндекс"
                    onClicked: backend.openOAuth()
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: "#9a9aa2"
                    text: "После входа скопируйте ссылку из адресной строки и вставьте её в поле выше — токен будет извлечён автоматически."
                }

                QQC2.Label {
                    text: "Загрузка"
                    font.bold: true
                    font.pixelSize: 15
                    Layout.topMargin: 6
                }
                QQC2.TextField {
                    id: downloadDirField
                    Layout.fillWidth: true
                    placeholderText: "~/Music/YandexMusic"
                }

                QQC2.Label {
                    text: "Внешний вид"
                    font.bold: true
                    font.pixelSize: 15
                    Layout.topMargin: 6
                }
                QQC2.CheckBox { id: showTitleCheck; text: "Показывать элементы управления волнами" }
                QQC2.CheckBox { id: showCoverCheck; text: "Показывать обложку трека" }
                QQC2.CheckBox { id: showProgressCheck; text: "Показывать шкалу времени" }
                QQC2.CheckBox { id: showVolumeCheck; text: "Показывать регулятор громкости" }
                QQC2.CheckBox { id: autoScaleCheck; text: "Автоматический масштаб под размер окна" }
                QQC2.CheckBox { id: framelessCheck; text: "Виджет без рамки окна (перетаскивание мышью по фону)" }
                QQC2.CheckBox { id: alwaysOnTopCheck; text: "Поверх других окон" }

                RowLayout {
                    spacing: 8
                    QQC2.Label { text: "Ручной масштаб, %:" }
                    QQC2.SpinBox { id: manualScaleSpin; from: 60; to: 300; stepSize: 10 }
                }
                RowLayout {
                    spacing: 8
                    QQC2.Label { text: "Акцентный цвет:" }
                    QQC2.TextField { id: accentField; Layout.preferredWidth: 120; placeholderText: "#fa2d48" }
                    Rectangle {
                        width: 28; height: 28; radius: 6
                        color: {
                            var raw = String(accentField.text || "").trim();
                            return /^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(raw) ? raw : "#fa2d48";
                        }
                        border.width: 1
                        border.color: "#66ffffff"
                    }
                }

                QQC2.Label {
                    text: "Поведение"
                    font.bold: true
                    font.pixelSize: 15
                    Layout.topMargin: 6
                }
                RowLayout {
                    spacing: 8
                    QQC2.Label { text: "Задержка колёсика:" }
                    QQC2.SpinBox {
                        id: wheelDelaySpin
                        from: 300; to: 5000; stepSize: 100
                        textFromValue: function(v) { return (v / 1000).toFixed(1) + " с"; }
                        valueFromText: function(t) {
                            var n = parseFloat(String(t).replace(",", ".").replace(/[^0-9.]/g, ""));
                            return isNaN(n) ? 1500 : Math.round(n * 1000);
                        }
                    }
                }
                RowLayout {
                    spacing: 8
                    QQC2.Label { text: "Таймер сна:" }
                    QQC2.SpinBox {
                        id: sleepTimeoutSpin
                        from: 1; to: 240; stepSize: 5
                        textFromValue: function(v) { return v + " мин"; }
                        valueFromText: function(t) {
                            var n = parseInt(String(t).replace(/[^0-9]/g, ""), 10);
                            return isNaN(n) ? 40 : n;
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            QQC2.Button { text: "Отмена"; onClicked: dlg.close() }
            QQC2.Button { text: "Сохранить"; onClicked: saveValues() }
        }
    }
}
