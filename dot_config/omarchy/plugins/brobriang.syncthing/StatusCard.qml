import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What the popup shows.
Column {
  id: root

  required property var strings
  required property var snapshot
  property bool acting: false
  property bool actionFailed: false

  readonly property bool reachable: snapshot.status !== "offline" && snapshot.status !== "connecting"

  signal openRequested()
  signal pauseRequested(bool paused)

  spacing: Style.space(10)

  function detail(row) {
    if (row.kind === "syncing") return strings.t("row.syncing").arg(Commons.I18n.formatNumber(row.percent))
    if (row.kind === "failed" || row.kind === "behind")
      return strings.tn("row." + row.kind, row.items).arg(Commons.I18n.formatNumber(row.items))
    return strings.t("row." + row.kind)
  }

  component Rows: Column {
    id: rows
    property alias rowModel: repeater.model
    width: root.width
    spacing: Style.space(6)
    Repeater {
      id: repeater
      StatusRow {
        required property var modelData
        width: rows.width
        name: modelData.name
        detail: root.detail(modelData)
        alert: modelData.kind === "failed" || modelData.kind === "stopped"
        dimmed: modelData.kind === "paused" || modelData.kind === "disconnected"
        showProgress: modelData.kind === "syncing"
        percent: modelData.percent
      }
    }
  }

  component Note: PlainText {
    width: root.width
    wrapMode: Text.WordWrap
    elide: Text.ElideNone
    font.pixelSize: Style.font.bodySmall
    opacity: 0.7
    horizontalAlignment: Text.AlignLeft
  }

  Item {
    width: parent.width
    implicitHeight: heading.implicitHeight
    PlainText {
      id: heading
      anchors.left: parent.left
      text: root.strings.t("title")
      font.pixelSize: Style.font.subtitle
      font.bold: true
    }
    PlainText {
      anchors.right: parent.right
      anchors.baseline: heading.baseline
      text: root.strings.t("status." + root.snapshot.status)
      color: root.snapshot.status === "problem" || root.snapshot.status === "offline"
        ? Commons.Color.urgent : Commons.Color.popups.text
    }
  }

  Note {
    visible: root.snapshot.status === "offline"
    text: root.strings.t("offline.hint")
  }

  PanelSeparator { visible: root.reachable; foreground: Commons.Color.popups.text }
  PanelSectionHeader { visible: root.reachable; text: root.strings.t("folders"); foreground: Commons.Color.popups.text }
  Rows { visible: root.reachable && root.snapshot.folders.length > 0; rowModel: root.snapshot.folders }
  Note { visible: root.reachable && root.snapshot.folders.length === 0; text: root.strings.t("folders.none") }

  PanelSeparator { visible: root.reachable; foreground: Commons.Color.popups.text }
  PanelSectionHeader { visible: root.reachable; text: root.strings.t("devices"); foreground: Commons.Color.popups.text }
  Rows { visible: root.reachable && root.snapshot.devices.length > 0; rowModel: root.snapshot.devices }
  Note { visible: root.reachable && root.snapshot.devices.length === 0; text: root.strings.t("devices.none") }

  PanelSeparator { visible: root.reachable; foreground: Commons.Color.popups.text }
  Note {
    visible: root.reachable && root.actionFailed
    color: Commons.Color.urgent
    opacity: 1
    text: root.strings.t("action.failed")
  }
  Row {
    visible: root.reachable
    spacing: Style.space(8)
    Button {
      bordered: true
      foreground: Commons.Color.popups.text
      iconText: "󰏌"
      text: root.strings.t("action.open")
      onClicked: root.openRequested()
    }
    Button {
      bordered: true
      foreground: Commons.Color.popups.text
      iconText: root.snapshot.allPaused ? "󰐊" : "󰏤"
      text: root.strings.t(root.snapshot.allPaused ? "action.resume" : "action.pause")
      enabled: root.snapshot.devices.length > 0 && !root.acting
      opacity: enabled ? 1 : 0.4
      onClicked: root.pauseRequested(!root.snapshot.allPaused)
    }
  }
}
