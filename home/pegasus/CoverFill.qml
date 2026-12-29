import QtQuick 2.12
import QtGraphicalEffects 1.12

// A blurred, zoomed copy of a cover, filling the parts of a square card the
// cover itself doesn't reach.
Item {
    id: root
    property var art: ""
    property Item mask

    layer.enabled: true
    layer.effect: OpacityMask {
        maskSource: root.mask
    }

    Image {
        id: small
        anchors.fill: parent
        source: root.art
        // The blur hides the low resolution.
        sourceSize.width: 96
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        visible: false
    }

    FastBlur {
        anchors.fill: parent
        source: small
        radius: 40
        visible: small.status === Image.Ready
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.2
        visible: small.status === Image.Ready
    }
}
