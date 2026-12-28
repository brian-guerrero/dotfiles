import QtQuick
import qs.Commons
import qs.Commons as Commons

// A folder or device: its name, what it is doing, and progress while syncing.
Item {
  id: root

  property string name: ""
  property string detail: ""
  property bool alert: false
  property bool dimmed: false
  property bool showProgress: false
  property int percent: 0

  implicitHeight: label.implicitHeight + (showProgress ? Style.space(6) : 0)

  PlainText {
    id: label
    anchors.left: parent.left
    anchors.right: status.left
    anchors.rightMargin: Style.space(12)
    text: root.name
    opacity: root.dimmed ? 0.6 : 1
    horizontalAlignment: Text.AlignLeft
  }

  PlainText {
    id: status
    anchors.right: parent.right
    anchors.baseline: label.baseline
    text: root.detail
    font.pixelSize: Style.font.bodySmall
    color: root.alert ? Commons.Color.urgent : Commons.Color.popups.text
    opacity: root.alert ? 1 : 0.6
  }

  Rectangle {
    visible: root.showProgress
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: Style.space(2)
    color: Commons.Util.alpha(Commons.Color.popups.text, 0.15)

    Rectangle {
      anchors.left: parent.left
      height: parent.height
      width: parent.width * root.percent / 100
      color: Commons.Color.accent
      Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    }
  }
}
