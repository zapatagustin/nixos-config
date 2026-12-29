import QtQuick
import org.kde.kwin.decoration

// Ink on paper: a 1px outline, a striped title bar while active and a hard
// offset shadow. Colours come from the scheme's [WM] group, so the dark and the
// light theme share this file: activeBackground is the bar, activeForeground
// the text, activeBlend the ink.
Decoration {
    id: root

    readonly property bool flat: decoration.client.maximized
    // The bar alone. Above it goes the outline, below it a 1px rule.
    readonly property int titleHeight: 28
    // KWin clips the client to a rectangle and Aurorae cannot change that, so
    // the bottom corners are rounded inside this strip, below the client.
    readonly property int lip: 5
    readonly property int shadow: 4
    readonly property int radius: flat ? 0 : 6
    readonly property color ink: options.titleBarBlendColor
    // Unused, but it has to be read: KWin builds a window's palette, and reports
    // its changes, only once somebody asks for it. Aurorae never does, and without
    // this the open windows keep the old colours after a light/dark switch.
    readonly property var clientPalette: decoration.client.palette

    DecorationOptions {
        id: options
        deco: decoration
    }

    Component.onCompleted: {
        borders.setBorders(1);
        borders.setTitle(titleHeight + 2);
        borders.bottom = lip;
        maximizedBorders.setAllBorders(0);
        maximizedBorders.setTitle(titleHeight + 1);
        // Never 0: Aurorae copies the shadow from these strips.
        padding.left = 1;
        padding.top = 1;
        padding.right = shadow;
        padding.bottom = shadow;
    }

    Rectangle {
        visible: !root.flat
        anchors.fill: frame
        anchors.leftMargin: root.shadow
        anchors.topMargin: root.shadow
        anchors.rightMargin: -root.shadow
        anchors.bottomMargin: -root.shadow
        radius: root.radius
        // On paper this stays the ink itself; on dark it is a step below it.
        color: Qt.darker(root.ink, 1.86)
    }

    Rectangle {
        id: frame

        anchors.fill: parent
        anchors.leftMargin: root.flat ? 0 : root.padding.left
        anchors.topMargin: root.flat ? 0 : root.padding.top
        anchors.rightMargin: root.flat ? 0 : root.padding.right
        anchors.bottomMargin: root.flat ? 0 : root.padding.bottom
        radius: root.radius
        color: options.titleBarColor
        border.width: root.flat ? 0 : 1
        border.color: root.ink

        Item {
            id: bar

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: frame.border.width
            height: root.titleHeight

            Text {
                id: title

                readonly property int room: buttons.x - 40

                // Centred between the ends of the two stripes.
                x: Math.round((10 + buttons.x - 8 - width) / 2)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(Math.ceil(implicitWidth), room)
                text: decoration.client.caption
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: options.fontColor
                // The pixel font has one good size; the native renderer keeps it on the grid.
                font.family: "PxPlus IBM VGA8"
                font.pixelSize: 16
                renderType: Text.NativeRendering
            }

            Stripes {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.right: title.left
                anchors.rightMargin: 8
            }

            Stripes {
                anchors.left: title.right
                anchors.leftMargin: 8
                anchors.right: buttons.left
                anchors.rightMargin: 8
            }

            Row {
                id: buttons

                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                TitleButton {
                    buttonType: DecorationOptions.DecorationButtonMinimize
                    visible: decoration.client.minimizeable
                    points: [[6, 8], [10, 12], [14, 8]]
                    ink: options.fontColor
                }
                TitleButton {
                    buttonType: DecorationOptions.DecorationButtonMaximizeRestore
                    visible: decoration.client.maximizeable
                    points: decoration.client.maximized ? [[10, 6], [14, 10], [10, 14], [6, 10], [10, 6]] : [[6, 12], [10, 8], [14, 12]]
                    ink: options.fontColor
                }
                TitleButton {
                    buttonType: DecorationOptions.DecorationButtonClose
                    visible: decoration.client.closeable
                    points: [[6.5, 6.5], [13.5, 13.5], null, [13.5, 6.5], [6.5, 13.5]]
                    ink: options.fontColor
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.bottom
                height: 1
                color: root.ink
            }

            Component.onCompleted: decoration.installTitleItem(bar)
        }
    }

    component Stripes: Column {
        // 13px in 28: the odd pixel goes above, level with the text.
        y: Math.ceil((parent.height - height) / 2)
        visible: decoration.client.active && width > 12
        spacing: 2
        Repeater {
            model: 5
            Rectangle {
                width: parent.width
                height: 1
                color: root.ink
            }
        }
    }
}
