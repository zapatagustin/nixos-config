import QtQuick
import org.kde.kwin.decoration

// A 20x20 button drawn as one polyline; null lifts the pen.
DecorationButton {
    id: button

    property var points: []
    property color ink

    width: 20
    height: 20
    onInkChanged: glyph.requestPaint()
    onPointsChanged: glyph.requestPaint()

    Rectangle {
        anchors.fill: parent
        radius: 4
        color: button.ink
        opacity: button.pressed ? 0.3 : button.hovered ? 0.15 : 0
    }

    Canvas {
        id: glyph

        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            ctx.strokeStyle = button.ink;
            ctx.lineWidth = 1.5;
            ctx.lineCap = "square";
            ctx.beginPath();
            let down = false;
            for (const p of button.points) {
                if (p === null)
                    down = false;
                else if (down)
                    ctx.lineTo(p[0], p[1]);
                else {
                    ctx.moveTo(p[0], p[1]);
                    down = true;
                }
            }
            ctx.stroke();
        }
    }
}
