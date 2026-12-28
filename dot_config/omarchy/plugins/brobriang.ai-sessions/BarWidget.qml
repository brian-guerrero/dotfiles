import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A bar icon and a keyboard-driven panel listing the sessions of the AI
// clients the user chose. sessions.py finds them and does the jumping; it
// runs only while the panel is open.
BarWidget {
  id: root
  moduleName: "brobriang.ai-sessions"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("sessions.py")).replace(/^file:\/\//, ""))
  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Util.alpha(foreground, 0.6)

  // --- shell contract: open/close/opened let a hotkey reach the panel ------

  property bool opened: false
  property bool popoutSwitchClosing: false

  function open() {
    if (opened) return
    query = ""
    clientFilter = ""
    cursor = 0
    errorKey = ""
    choosing = chosen.length === 0
    draft = chosen.slice()
    opened = true
    if (!clientsProcess.running) clientsProcess.running = true
    refresh()
  }
  function close() { opened = false }
  function toggle() { opened ? close() : open() }
  function closeForPopoutSwitch() {
    popoutSwitchClosing = true
    close()
    Qt.callLater(function() { root.popoutSwitchClosing = false })
  }

  // --- choosing clients ----------------------------------------------------

  readonly property var chosen: {
    var saved = setting("clients", [])
    return saved instanceof Array ? saved.filter(function(id) { return typeof id === "string" }) : []
  }
  property var clients: []
  property bool choosing: true
  property var draft: []

  function toggleClient(index) {
    var client = clients[index]
    if (!client || !client.installed) return
    draft = draft.indexOf(client.id) >= 0
      ? draft.filter(function(id) { return id !== client.id })
      : draft.concat([client.id])
  }

  function startChoosing() {
    draft = chosen.slice()
    query = ""
    cursor = 0
    choosing = true
  }

  function saveChoice() {
    var installed = clients.filter(function(client) { return client.installed && root.draft.indexOf(client.id) >= 0 })
    if (installed.length === 0) return
    var entry = { id: root.moduleName }
    for (var key in root.settings) if (key !== "id") entry[key] = root.settings[key]
    entry.clients = installed.map(function(client) { return client.id })
    // Applied here first; the write comes back through the bar as the same value.
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
    sessions = []
    loaded = false
    clientFilter = ""
    cursor = 0
    choosing = false
    refresh()
  }

  // --- sessions ------------------------------------------------------------

  property var sessions: []
  property bool loaded: false
  property string errorKey: ""
  property string query: ""
  property string clientFilter: ""
  property int cursor: 0
  property real now: Date.now()

  readonly property var tabs: {
    var known = clients.filter(function(client) { return root.chosen.indexOf(client.id) >= 0 })
    return known.length < 2 ? [] : [{ id: "", name: strings.t("list.all") }].concat(known)
  }

  readonly property var shown: {
    var words = query.toLowerCase().split(/\s+/).filter(function(word) { return word !== "" })
    return sessions.filter(function(item) {
      if (root.clientFilter !== "" && item.client !== root.clientFilter) return false
      var text = (item.title + " " + item.folder + " " + item.name).toLowerCase()
      return words.every(function(word) { return text.indexOf(word) >= 0 })
    })
  }

  // The client rows and the button below them, or the sessions.
  readonly property int rowCount: choosing ? clients.length + 1 : shown.length

  function refresh() {
    if (choosing || chosen.length === 0 || listProcess.running) return
    listProcess.command = ["python3", script, "list"].concat(chosen)
    listProcess.running = true
  }

  function takeSessions(text) {
    try {
      var result = JSON.parse(text)
      // Keep the cursor on its session as others come, go and reorder.
      var current = cursor > 0 ? shown[cursor] : null
      now = Date.now()
      if (JSON.stringify(result.sessions) !== JSON.stringify(sessions)) {
        sessions = result.sessions
        if (current) {
          var index = shown.findIndex(function(item) { return item.id === current.id })
          cursor = index >= 0 ? index : Math.max(0, Math.min(cursor, shown.length - 1))
        }
      }
      if (result.failed.length > 0) errorKey = "error.list"
      else if (errorKey === "error.list") errorKey = ""
    } catch (error) {
      errorKey = "error.list"
    }
    loaded = true
  }

  function jumpTo(item) {
    if (!item || jumpProcess.running) return
    errorKey = ""
    jumpProcess.command = ["python3", script, "jump", item.client, item.id]
    jumpProcess.running = true
  }

  function finishJump(text) {
    var result = ""
    try { result = JSON.parse(text).result } catch (error) {}
    if (result === "ok") { close(); return }
    errorKey = ["gone", "nodir", "hidden"].indexOf(result) >= 0 ? "error." + result : "error.jump"
  }

  function ago(updated) {
    var minutes = Math.floor((now - updated) / 60000)
    if (minutes < 1) return strings.t("time.now")
    if (minutes < 60) return strings.tn("time.minutes", minutes).arg(Commons.I18n.formatNumber(minutes))
    var hours = Math.floor(minutes / 60)
    if (hours < 24) return strings.tn("time.hours", hours).arg(Commons.I18n.formatNumber(hours))
    var days = Math.floor(hours / 24)
    return strings.tn("time.days", days).arg(Commons.I18n.formatNumber(days))
  }

  function statusText(item) {
    if (!item.live) return ago(item.updated)
    if (item.status === "busy") return strings.t("status.busy")
    if (item.status === "waiting") return strings.t("status.waiting")
    return strings.t("status.running")
  }

  // --- keyboard ------------------------------------------------------------

  function move(step) {
    if (rowCount > 0) cursor = Math.max(0, Math.min(rowCount - 1, cursor + step))
  }

  function moveTab(step) {
    if (choosing || tabs.length === 0) return
    var index = tabs.findIndex(function(tab) { return tab.id === root.clientFilter })
    clientFilter = tabs[(index + step + tabs.length) % tabs.length].id
    cursor = 0
  }

  function activate() {
    if (!choosing) jumpTo(shown[cursor])
    else if (cursor < clients.length) toggleClient(cursor)
    else saveChoice()
  }

  function back() {
    if (choosing && chosen.length > 0) { choosing = false; cursor = 0; refresh() }
    else if (!choosing && query !== "") { query = ""; cursor = 0 }
    else close()
  }

  function handleKey(event) {
    var control = (event.modifiers & Qt.ControlModifier) !== 0
    var key = Util.readingKey(event)
    event.accepted = true
    if (key === Qt.Key_Escape) back()
    else if (key === Qt.Key_Down || (control && key === Qt.Key_J)) move(1)
    else if (key === Qt.Key_Up || (control && key === Qt.Key_K)) move(-1)
    else if (key === Qt.Key_PageDown) move(6)
    else if (key === Qt.Key_PageUp) move(-6)
    else if (key === Qt.Key_Right) moveTab(1)
    else if (key === Qt.Key_Left) moveTab(-1)
    else if (key === Qt.Key_Return || key === Qt.Key_Enter) activate()
    else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
      if (bar) bar.switchPanelFrom(root, key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1)
    }
    else if (control && key === Qt.Key_O && !choosing) startChoosing()
    else if (choosing && key === Qt.Key_Space) activate()
    else if (!choosing) event.accepted = false  // typed into the filter
  }

  // --- pieces --------------------------------------------------------------

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: clientsProcess
    command: ["python3", root.script, "clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { root.clients = JSON.parse(text) } catch (error) { root.errorKey = "error.list" }
      }
    }
  }
  Process {
    id: listProcess
    stdout: StdioCollector { onStreamFinished: root.takeSessions(text) }
  }
  Process {
    id: jumpProcess
    stdout: StdioCollector { onStreamFinished: root.finishJump(text) }
  }
  Timer {
    interval: 4000
    repeat: true
    running: root.opened && !root.choosing
    onTriggered: root.refresh()
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰠢"
    tooltipText: strings.t("tooltip")
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    focusTarget: loadedContent ? loadedContent.input : null
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: Item {
      id: view
      property alias input: input
      implicitHeight: column.implicitHeight

      Item { id: keys; Keys.onPressed: function(event) { root.handleKey(event) } }
      PointerMoveGate { id: hoverGate; referenceItem: view }

      Column {
        id: column
        width: parent.width
        spacing: Style.spacing.lg

        Item {
          width: parent.width
          height: Math.max(title.implicitHeight, gear.height)

          Label {
            id: title
            anchors.left: parent.left
            anchors.right: gear.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.choosing ? strings.t("setup.title") : strings.t("list.title")
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          PanelActionButton {
            id: gear
            visible: !root.choosing
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰢻"
            foreground: root.foreground
            tooltipText: strings.t("list.choose")
            onClicked: root.startChoosing()
          }
        }

        Label {
          visible: root.choosing
          width: parent.width
          text: strings.t("setup.subtitle")
          color: root.dim
        }

        // Holds the keyboard on both screens; seen only as the filter.
        Item {
          width: parent.width
          height: root.choosing ? 0 : Style.spacing.controlHeight
          opacity: root.choosing ? 0 : 1

          CursorSurface { anchors.fill: parent; bordered: true; foreground: root.foreground }
          Label {
            anchors.fill: input
            visible: input.text === "" && input.preeditText === ""
            verticalAlignment: Text.AlignVCenter
            text: strings.t("list.search")
            color: root.dim
          }
          FilterInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: Style.spacing.controlPaddingX
            anchors.rightMargin: Style.spacing.controlPaddingX
            verticalAlignment: TextInput.AlignVCenter
            keyHandler: keys
            maximumLength: 100
            color: root.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            onTextEdited: { root.query = text; root.cursor = 0 }
            Connections {
              target: root
              function onQueryChanged() { if (input.text !== root.query) input.text = root.query }
            }
          }
        }

        Row {
          visible: !root.choosing && root.tabs.length > 0
          spacing: Style.spacing.sm
          Repeater {
            model: root.tabs
            CursorSurface {
              id: tab
              required property var modelData
              width: tabLabel.implicitWidth + Style.spacing.controlPaddingX * 2
              height: tabLabel.implicitHeight + Style.spacing.sm * 2
              current: root.clientFilter === modelData.id
              foreground: root.foreground
              Label { id: tabLabel; anchors.centerIn: parent; text: tab.modelData.name; font.pixelSize: Style.font.bodySmall }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.clientFilter = tab.modelData.id; root.cursor = 0 }
              }
            }
          }
        }

        // Choosing clients
        Column {
          visible: root.choosing
          width: parent.width
          spacing: Style.spacing.xxs

          Repeater {
            model: root.clients
            CursorSurface {
              id: clientRow
              required property var modelData
              required property int index
              readonly property bool picked: root.draft.indexOf(modelData.id) >= 0 && modelData.installed
              width: parent.width
              height: Style.space(34)
              hasCursor: root.cursor === index
              foreground: root.foreground
              opacity: modelData.installed ? 1 : 0.5

              Label {
                id: box
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                text: clientRow.picked ? "󰄲" : "󰄱"
                color: clientRow.picked ? Commons.Color.accent : root.foreground
                font.pixelSize: Style.font.icon
              }
              Label {
                anchors.left: box.right
                anchors.leftMargin: Style.spacing.lg
                anchors.verticalCenter: parent.verticalCenter
                text: clientRow.modelData.name
              }
              Label {
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                visible: !clientRow.modelData.installed
                text: strings.t("setup.missing")
                color: root.dim
                font.pixelSize: Style.font.bodySmall
              }
              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: clientRow.modelData.installed ? Qt.PointingHandCursor : Qt.ArrowCursor
                onPositionChanged: function(mouse) { if (hoverGate.moved(this, mouse)) root.cursor = clientRow.index }
                onClicked: { root.cursor = clientRow.index; root.toggleClient(clientRow.index) }
              }
            }
          }

          Item { width: 1; height: Style.spacing.md }

          CursorSurface {
            width: parent.width
            height: Style.space(34)
            bordered: true
            hasCursor: root.cursor === root.clients.length
            foreground: root.foreground
            opacity: root.draft.length > 0 ? 1 : 0.5
            Label { anchors.centerIn: parent; text: strings.t("setup.done"); font.bold: true }
            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onPositionChanged: function(mouse) { if (hoverGate.moved(this, mouse)) root.cursor = root.clients.length }
              onClicked: root.saveChoice()
            }
          }
        }

        // Sessions
        ListView {
          id: list
          readonly property real rowHeight: Style.space(46)
          visible: !root.choosing && count > 0
          width: parent.width
          height: Math.min(count, 9) * rowHeight
          clip: true
          interactive: false
          boundsBehavior: Flickable.StopAtBounds
          model: root.choosing ? [] : root.shown

          function follow() {
            if (count > 0) positionViewAtIndex(Math.min(root.cursor, count - 1), ListView.Contain)
          }
          onModelChanged: { hoverGate.reset(); Qt.callLater(list.follow) }
          Connections {
            target: root
            function onCursorChanged() { list.follow() }
          }
          WheelScroll { flickable: list; stepHeight: list.rowHeight / 2; gate: hoverGate }

          delegate: CursorSurface {
            id: row
            required property var modelData
            required property int index
            width: ListView.view.width
            height: list.rowHeight
            hasCursor: root.cursor === index
            foreground: root.foreground

            Rectangle {
              id: dot
              anchors.left: parent.left
              anchors.leftMargin: Style.spacing.controlPaddingX
              anchors.verticalCenter: name.verticalCenter
              width: Style.space(7)
              height: width
              radius: width / 2
              color: row.modelData.live ? Commons.Color.accent : "transparent"
              border.width: row.modelData.live ? 0 : 1
              border.color: root.dim
            }
            Label {
              id: name
              anchors.left: dot.right
              anchors.leftMargin: Style.spacing.lg
              anchors.right: when.left
              anchors.rightMargin: Style.spacing.lg
              anchors.bottom: parent.verticalCenter
              text: row.modelData.title || strings.t("list.untitled")
            }
            Label {
              id: when
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.controlPaddingX
              anchors.verticalCenter: name.verticalCenter
              text: root.statusText(row.modelData)
              color: row.modelData.live ? Commons.Color.accent : root.dim
              font.pixelSize: Style.font.bodySmall
            }
            Label {
              id: folder
              anchors.left: name.left
              anchors.right: client.left
              anchors.rightMargin: Style.spacing.lg
              anchors.top: parent.verticalCenter
              anchors.topMargin: Style.spacing.xxs
              text: row.modelData.folder
              color: root.dim
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideMiddle
            }
            Label {
              id: client
              anchors.right: when.right
              anchors.verticalCenter: folder.verticalCenter
              text: row.modelData.name
              color: root.dim
              font.pixelSize: Style.font.bodySmall
            }
            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onPositionChanged: function(mouse) { if (hoverGate.moved(this, mouse)) root.cursor = row.index }
              onClicked: { root.cursor = row.index; root.jumpTo(row.modelData) }
            }
          }
        }

        Label {
          visible: !root.choosing && list.count === 0
          width: parent.width
          topPadding: Style.spacing.huge
          bottomPadding: Style.spacing.huge
          horizontalAlignment: Text.AlignHCenter
          color: root.dim
          text: !root.loaded ? strings.t("list.loading")
            : (root.sessions.length === 0 ? strings.t("list.empty") : strings.t("list.noMatch"))
        }

        Label {
          visible: root.errorKey !== ""
          width: parent.width
          wrapMode: Text.Wrap
          text: root.errorKey !== "" ? strings.t(root.errorKey) : ""
          color: Commons.Color.urgent
        }

        Label {
          width: parent.width
          text: root.choosing ? strings.t("setup.hint") : strings.t("list.hint")
          color: root.dim
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
