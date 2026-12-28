import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What the panel shows, and its keyboard.
PanelKeyCatcher {
  id: root

  required property var strings
  required property var podman

  property int cursor: 0
  property int column: 0
  // The buttons show a cursor only while the keyboard is driving.
  property bool keyboardDriving: false

  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Commons.Util.alpha(foreground, 0.6)
  readonly property var rows: podman.rows
  property string cursorKey: ""
  // The row asking whether to remove it, and its button the keyboard is on:
  // 0 removes, 1 cancels.
  property string confirmKey: ""
  property int confirmColumn: 1

  signal dismissed()
  signal editRequested(string file)
  signal createRequested(string description)

  implicitHeight: column_.implicitHeight
  blocked: description.activeFocus

  function reset() {
    cursor = 0
    column = 0
    cursorKey = rows.length > 0 ? rows[0].key : ""
    keyboardDriving = false
    confirmKey = ""
    hoverGate.reset()
  }

  function setCursor(index) {
    cursor = Math.max(0, Math.min(rows.length - 1, index))
    cursorKey = rows[cursor] ? rows[cursor].key : ""
  }

  // Stay on the same pod as others come and go.
  onRowsChanged: {
    var index = rows.findIndex(function(row) { return row.key === root.cursorKey })
    setCursor(index >= 0 ? index : cursor)
    if (!rows.some(function(row) { return row.key === root.confirmKey && row.removable })) confirmKey = ""
  }

  function request(row, action) {
    if (!row) return
    var asked = confirmKey === row.key
    confirmKey = ""
    if (action === "cancel") return
    if (action === "askremove") {
      if (podman.busy[row.key]) return
      podman.clearError()
      if (!row.removable) { podman.fail("stopfirst", row.name, ""); return }
      confirmColumn = 1
      confirmKey = row.key
    } else if (action === "remove") {
      if (asked && row.removable) podman.act(row, "remove")
    } else if (action === "edit") {
      if (row.file !== "") editRequested(row.file)
      else podman.fail("nofile", row.name, "")
    } else {
      podman.act(row, action === "toggle" ? (row.on ? "stop" : "start") : action)
    }
  }

  // How many containers go with a pod.
  function memberCount(index) {
    var count = 0
    if (rows[index].kind === "pod" && !rows[index].child)
      while (rows[index + 1 + count] && rows[index + 1 + count].child) count++
    return count
  }

  function submit() {
    var text = description.text.trim()
    if (text === "") { description.forceActiveFocus(); return }
    description.text = ""
    createRequested(text)
  }

  onCloseRequested: {
    if (confirmKey !== "") confirmKey = ""
    else dismissed()
  }
  onDeleteRequested: {
    if (keyboardDriving) request(rows[cursor], "askremove")
    else keyboardDriving = true
  }
  onMoveRequested: function(dx, dy) {
    if (confirmKey !== "") {
      if (keyboardDriving && dx !== 0) confirmColumn = Math.max(0, Math.min(1, confirmColumn + dx))
      if (dy !== 0) confirmKey = ""
      keyboardDriving = true
      return
    }
    if (dy > 0 && (rows.length === 0 || cursor === rows.length - 1)) { description.forceActiveFocus(); return }
    // The first key only shows where the cursor is.
    if (keyboardDriving) {
      setCursor(cursor + dy)
      column = Math.max(0, Math.min(3, column + dx))
    }
    keyboardDriving = true
  }
  onActivateRequested: {
    if (!keyboardDriving) keyboardDriving = true
    else if (rows[cursor] && confirmKey === rows[cursor].key) request(rows[cursor], confirmColumn === 0 ? "remove" : "cancel")
    else if (confirmKey === "") request(rows[cursor], ["toggle", "restart", "edit", "askremove"][column])
  }
  onTextKey: function(text, modifiers) {
    if (confirmKey !== "") return
    if (modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return
    if (text === "n") { description.forceActiveFocus(); return }
    var action = { s: "toggle", r: "restart", e: "edit" }[text]
    if (!action) return
    // Only act on a row the user can see is chosen.
    if (keyboardDriving) request(rows[cursor], action)
    else keyboardDriving = true
  }

  PointerMoveGate { id: hoverGate; referenceItem: root }

  Column {
    id: column_
    width: parent.width
    spacing: Style.spacing.lg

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
        visible: root.rows.length > 0
        text: root.strings.tn("running", root.podman.runningCount).arg(Commons.I18n.formatNumber(root.podman.runningCount))
        color: root.dim
        font.pixelSize: Style.font.bodySmall
      }
    }

    ListView {
      id: list
      readonly property real rowHeight: Style.space(46)
      visible: count > 0
      width: parent.width
      height: Math.min(count, 9) * rowHeight
      clip: true
      interactive: false
      boundsBehavior: Flickable.StopAtBounds
      model: root.rows

      function follow() {
        if (count > 0) positionViewAtIndex(Math.min(root.cursor, count - 1), ListView.Contain)
      }
      onModelChanged: { hoverGate.reset(); Qt.callLater(list.follow) }
      Connections {
        target: root
        function onCursorChanged() { list.follow() }
      }
      WheelScroll { flickable: list; stepHeight: list.rowHeight / 2; gate: hoverGate }

      delegate: PodRow {
        id: podRow
        required property var modelData
        required property int index
        width: ListView.view.width
        height: list.rowHeight
        strings: root.strings
        row: modelData
        busyAction: root.podman.busy[modelData.key] || ""
        hasCursor: root.cursor === index && !description.activeFocus
        cursorAction: hasCursor && root.keyboardDriving ? (confirming ? root.confirmColumn : root.column) : -1
        confirming: root.confirmKey === modelData.key
        memberCount: root.memberCount(index)
        onActionRequested: function(action) {
          root.setCursor(index)
          root.request(modelData, action)
        }
        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.NoButton
          onPositionChanged: function(mouse) {
            if (!hoverGate.moved(this, mouse)) return
            root.keyboardDriving = false
            root.setCursor(podRow.index)
          }
        }
      }
    }

    PlainText {
      visible: root.rows.length === 0 && !root.podman.listFailed
      width: parent.width
      topPadding: Style.spacing.huge
      bottomPadding: Style.spacing.huge
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.Wrap
      color: root.dim
      text: root.strings.t(root.podman.loaded ? "empty" : "loading")
    }

    PlainText {
      visible: root.podman.listFailed
      width: parent.width
      wrapMode: Text.Wrap
      color: Commons.Color.urgent
      text: root.strings.t("error.list")
    }

    Column {
      visible: root.podman.failedAction !== ""
      width: parent.width
      spacing: Style.spacing.xxs
      PlainText {
        width: parent.width
        wrapMode: Text.Wrap
        color: root.podman.failedAction === "nofile" ? root.foreground : Commons.Color.urgent
        text: root.podman.failedAction !== "" ? root.strings.t("error." + root.podman.failedAction).arg(root.podman.failedName) : ""
      }
      PlainText {
        visible: text !== ""
        width: parent.width
        wrapMode: Text.Wrap
        maximumLineCount: 4
        color: root.dim
        font.pixelSize: Style.font.bodySmall
        text: root.podman.failedReason
      }
    }

    PanelSeparator { foreground: root.foreground }
    PanelSectionHeader { text: root.strings.t("new.title"); foreground: root.foreground }

    Item {
      width: parent.width
      implicitHeight: Math.max(description.implicitHeight, create.implicitHeight)

      TextField {
        id: description
        anchors.left: parent.left
        anchors.right: create.left
        anchors.rightMargin: Style.spacing.md
        anchors.verticalCenter: parent.verticalCenter
        foreground: root.foreground
        maximumLength: 1000
        placeholderText: root.strings.t("new.placeholder")
        onAccepted: root.submit()
        Keys.onEscapePressed: root.forceActiveFocus()
        Keys.onUpPressed: { root.keyboardDriving = true; root.forceActiveFocus() }
      }
      Button {
        id: create
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        bordered: true
        foreground: root.foreground
        iconText: "󰙴"
        text: root.strings.t("new.create")
        onClicked: root.submit()
      }
    }

    PlainText {
      width: parent.width
      text: root.strings.t("hint")
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }
}
