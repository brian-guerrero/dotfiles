import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Prompt.js" as Prompt

// A bar icon and a keyboard-driven panel for Podman's pods and containers.
BarWidget {
  id: root
  moduleName: "brobriang.pods"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // --- shell contract: open/close/opened let a hotkey reach the panel ------

  property bool opened: false
  property bool popoutSwitchClosing: false

  function open() {
    if (opened) return
    backend.clearError()
    if (panel.loadedContent) panel.loadedContent.reset()
    opened = true
  }
  function close() { opened = false }
  function toggle() { opened ? close() : open() }
  function closeForPopoutSwitch() {
    popoutSwitchClosing = true
    close()
    Qt.callLater(function() { root.popoutSwitchClosing = false })
  }

  Commons.Translations { id: catalog; directory: Qt.resolvedUrl("i18n") }
  Podman { id: backend; watching: root.opened }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰆧"
    tooltipText: catalog.t("tooltip")
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PodCard {
      strings: catalog
      podman: backend
      onDismissed: root.close()
      onTabRequested: function(direction) { if (root.bar) root.bar.switchPanelFrom(root, direction) }
      onEditRequested: function(file) {
        root.close()
        Commons.Util.execArgv(["omarchy-launch-editor", file])
      }
      onCreateRequested: function(description) {
        root.close()
        Commons.Util.execArgv(["omarchy-agent", "--pick", "--prompt", Prompt.forNewPod(description)])
      }
    }
  }
}
