import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "brobriang.syncthing"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // live: false with a snapshot of your own previews any state.
  property alias live: client.live
  property alias baseUrl: client.baseUrl
  property alias configPath: client.configPath
  property alias snapshot: client.snapshot
  property bool popupOpen: false

  readonly property string status: snapshot.status
  readonly property bool alerting: status === "problem" || status === "offline"
  readonly property bool spinning: status === "syncing" && visible && !underFullscreen && !Style.reduceMotion

  function close() { popupOpen = false }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  Client { id: client }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.alerting ? "󰓧" : root.status === "paused" ? "󰓨" : "󰓦"
    active: root.alerting
    dimmed: root.status === "paused" || root.status === "connecting" || root.status === "empty"
    tooltipText: strings.t("tooltip." + root.status)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
    }

    NumberAnimation on textRotation {
      from: 0
      to: 360
      duration: Style.duration(2000)
      loops: Animation.Infinite
      running: root.spinning
      onStopped: button.textRotation = 0
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(card.implicitHeight, Style.space(480))

    Flickable {
      anchors.fill: parent
      contentHeight: card.implicitHeight
      interactive: contentHeight > height
      boundsBehavior: Flickable.StopAtBounds
      clip: true

      StatusCard {
        id: card
        width: parent.width
        strings: strings
        snapshot: root.snapshot
        acting: client.acting
        actionFailed: client.actionFailed
        onOpenRequested: {
          root.close()
          Commons.Util.execArgv(["omarchy-launch-browser", client.baseUrl])
        }
        onPauseRequested: function(paused) { client.setPaused(paused) }
      }
    }
  }
}
