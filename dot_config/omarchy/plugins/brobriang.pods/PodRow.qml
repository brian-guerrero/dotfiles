import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A pod or container: what it is, how it's doing, and what can be done to it.
CursorSurface {
  id: root

  required property var strings
  required property var row
  property string busyAction: ""
  // The button the keyboard is on, or -1.
  property int cursorAction: -1
  // While asking whether to remove it. The keyboard's button is then 0 or 1.
  property bool confirming: false
  property int memberCount: 0

  readonly property color dim: Commons.Util.alpha(foreground, 0.6)
  readonly property bool alerting: busyAction === "" && (row.state === "failed" || row.state === "unhealthy")
  readonly property bool quadlet: /\.(container|pod|kube)$/.test(row.file)
  // The count goes in first: a name could hold a %2 of its own.
  readonly property string removeTitle: memberCount > 0
    ? strings.tn("remove.podtitle", memberCount).replace("%2", Commons.I18n.formatNumber(memberCount)).arg(row.name)
    : strings.t("remove.title").arg(row.name)
  readonly property string removeDetail: strings.t(!quadlet ? "remove.plain" : memberCount > 0 ? "remove.files" : "remove.file")
  readonly property Item buttonArea: confirming ? confirmButtons : buttons
  readonly property string shownState: busyAction === "remove" ? "removing" : busyAction === "start" ? "starting" : busyAction === "stop" ? "stopping"
    : busyAction === "restart" ? "restarting" : row.state

  signal actionRequested(string action)

  foreground: Commons.Color.popups.text

  PlainText {
    id: icon
    anchors.left: parent.left
    anchors.leftMargin: Style.spacing.controlPaddingX + (root.row.child ? Style.space(20) : 0)
    anchors.verticalCenter: parent.verticalCenter
    text: root.row.kind === "pod" ? "󰋘" : "󰆧"
    font.pixelSize: Style.font.icon
    color: root.alerting ? Commons.Color.urgent : root.row.on ? Commons.Color.accent : root.dim
  }

  PlainText {
    id: name
    anchors.left: icon.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: root.buttonArea.left
    anchors.rightMargin: Style.spacing.lg
    anchors.bottom: parent.verticalCenter
    text: root.confirming ? root.removeTitle : root.row.name
    elide: root.confirming ? Text.ElideMiddle : Text.ElideRight
    font.bold: root.row.kind === "pod"
  }

  PlainText {
    id: status
    anchors.left: name.left
    anchors.top: parent.verticalCenter
    anchors.topMargin: Style.spacing.xxs
    visible: !root.confirming
    text: root.strings.t("state." + root.shownState)
    font.pixelSize: Style.font.bodySmall
    color: root.alerting ? Commons.Color.urgent : root.dim
  }

  PlainText {
    anchors.left: status.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: root.buttonArea.left
    anchors.rightMargin: Style.spacing.lg
    anchors.verticalCenter: status.verticalCenter
    visible: !root.confirming
    text: [root.row.ports, root.row.detail].filter(function(part) { return part !== "" }).join("  ")
    font.pixelSize: Style.font.bodySmall
    color: root.dim
  }

  PlainText {
    visible: root.confirming
    anchors.left: name.left
    anchors.right: name.right
    anchors.top: status.top
    text: root.removeDetail
    font.pixelSize: Style.font.bodySmall
    color: root.dim
  }

  Row {
    id: confirmButtons
    visible: root.confirming
    z: 1
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.sm
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xs

    Button {
      bordered: true
      foreground: Commons.Color.urgent
      fontSize: Style.font.bodySmall
      text: root.strings.t("action.remove")
      hasCursor: root.cursorAction === 0
      onClicked: root.actionRequested("remove")
    }
    Button {
      bordered: true
      foreground: root.foreground
      fontSize: Style.font.bodySmall
      text: root.strings.t("action.cancel")
      hasCursor: root.cursorAction === 1
      onClicked: root.actionRequested("cancel")
    }
  }

  Row {
    id: buttons
    visible: !root.confirming
    // Above the row's own mouse area.
    z: 1
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.sm
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xxs

    PanelActionButton {
      iconText: root.row.on ? "󰓛" : "󰐊"
      foreground: root.foreground
      enabled: root.busyAction === ""
      hasCursor: root.cursorAction === 0
      outlined: hasCursor
      tooltipText: root.strings.t(root.row.on ? "action.stop" : "action.start")
      onClicked: root.actionRequested("toggle")
    }
    PanelActionButton {
      iconText: "󰜉"
      foreground: root.foreground
      enabled: root.busyAction === ""
      hasCursor: root.cursorAction === 1
      outlined: hasCursor
      tooltipText: root.strings.t("action.restart")
      onClicked: root.actionRequested("restart")
    }
    PanelActionButton {
      iconText: "󰏫"
      foreground: root.foreground
      opacity: root.row.file !== "" ? 1 : 0.35
      hasCursor: root.cursorAction === 2
      outlined: hasCursor
      tooltipText: root.strings.t(root.row.file !== "" ? "action.edit" : "action.nofile")
      onClicked: root.actionRequested("edit")
    }
    PanelActionButton {
      iconText: "󰩺"
      foreground: root.foreground
      hoverColor: root.row.removable ? Commons.Color.urgent : root.foreground
      enabled: root.busyAction === ""
      opacity: root.row.removable ? 1 : 0.35
      hasCursor: root.cursorAction === 3
      outlined: hasCursor
      tooltipText: root.strings.t(root.row.removable ? "action.remove" : "action.stopfirst")
      onClicked: root.actionRequested("askremove")
    }
  }
}
