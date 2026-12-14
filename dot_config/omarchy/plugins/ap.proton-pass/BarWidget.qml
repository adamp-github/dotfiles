import QtQuick
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "ap.proton-pass"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Fixed command: focus the Proton Pass app window (matched by its exact
  // class, so browser tabs titled "Proton Pass" are ignored), launch it
  // otherwise, and say how to install it when the binary is missing.
  readonly property string launchCommand:
    "addr=$(hyprctl clients -j | jq -r '.[] | select(.class == \"proton-pass\") | .address' | head -n1); "
    + "if [ -n \"$addr\" ]; then "
    + "hyprctl dispatch \"hl.dsp.focus({ window = \\\"address:$addr\\\" })\" >/dev/null 2>&1 "
    + "|| hyprctl dispatch focuswindow \"address:$addr\"; "
    + "elif command -v proton-pass >/dev/null; then setsid uwsm-app -- proton-pass; "
    + "else omarchy-notification-send 'Proton Pass' \"" + strings.t("missing") + "\"; fi"

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0BC4}"
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.bar.run(root.launchCommand)
    }
  }
}
