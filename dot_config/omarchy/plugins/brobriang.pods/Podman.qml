import QtQuick
import Quickshell.Io

// Runs pods.py: reads the list every few seconds while watching, and starts,
// stops and restarts. Nothing runs while the panel is closed, except an action
// that is still finishing.
Item {
  id: root

  property bool watching: false
  property var rows: []
  property bool loaded: false
  property bool listFailed: false
  // Row key to the action under way on it.
  property var busy: ({})
  property string failedAction: ""
  property string failedName: ""
  property string failedReason: ""

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("pods.py")).replace(/^file:\/\//, ""))
  readonly property int runningCount: rows.filter(function(row) { return row.on && !row.child }).length

  visible: false
  onWatchingChanged: if (watching) refresh()

  function refresh() {
    if (!listProcess.running) listProcess.running = true
  }

  function clearError() { failedAction = "" }

  function fail(action, name, reason) {
    failedName = name
    failedReason = reason
    failedAction = action
  }

  function act(row, action) {
    if (busy[row.key]) return
    clearError()
    var process = actionProcess.createObject(root, { rowKey: row.key, rowName: row.name, action: action })
    process.command = ["python3", script, "act", action, row.kind, row.id, row.unit, row.file]
    setBusy(row.key, action)
    process.running = true
  }

  function setBusy(key, action) {
    var next = Object.assign({}, busy)
    if (action) next[key] = action
    else delete next[key]
    busy = next
  }

  function takeRows(text) {
    var result = null
    try { result = JSON.parse(text) } catch (error) {}
    loaded = true
    listFailed = !result || !Array.isArray(result.rows)
    if (!listFailed && JSON.stringify(result.rows) !== JSON.stringify(rows)) rows = result.rows
  }

  Process {
    id: listProcess
    command: ["python3", root.script, "list"]
    stdout: StdioCollector { onStreamFinished: root.takeRows(text) }
  }

  Timer {
    interval: 3000
    repeat: true
    running: root.watching
    onTriggered: root.refresh()
  }

  Component {
    id: actionProcess
    Process {
      id: process
      property string rowKey: ""
      property string rowName: ""
      property string action: ""
      stdout: StdioCollector { id: answer }
      onExited: {
        var result = null
        try { result = JSON.parse(answer.text) } catch (error) {}
        if (!result || !result.ok) root.fail(action, rowName, result ? String(result.error) : "")
        root.setBusy(rowKey, "")
        root.refresh()
        process.destroy()
      }
    }
  }
}
