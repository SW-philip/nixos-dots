import QtQuick 2.7
import QtQuick.Window 2.2

// Follows the output the Pegasus window is on, so every way of launching it
// gets the right theme. HDMI-A-1 is the living-room TV.
FocusScope {
    focus: true

    Loader {
        anchors.fill: parent
        focus: true
        source: Screen.name === "HDMI-A-1" ? "../refios/theme.qml" : "../colorful/theme.qml"
        // COLORFUL's root never asks for focus, so without this it gets no pad or key input.
        onLoaded: item.focus = true
    }
}
