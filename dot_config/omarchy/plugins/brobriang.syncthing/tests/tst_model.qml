import QtQuick
import QtTest
import "../Model.js" as Model

// Run with: QML_XHR_ALLOW_FILE_READ=1 QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input <this folder>
TestCase {
  name: "SyncthingModel"

  function folder(answer, config) {
    return Model.folderRow(Object.assign({ id: "docs", label: "Documents" }, config || {}), answer)
  }

  function test_folder_kinds() {
    compare(folder({ state: "idle" }).kind, "idle")
    compare(folder({ state: "scanning" }).kind, "scanning")
    compare(folder({ state: "sync-waiting", needTotalItems: 2 }).kind, "waiting")
    compare(folder({ state: "idle", needTotalItems: 3 }).kind, "behind")
    compare(folder({ state: "idle", needTotalItems: 3, pullErrors: 2 }).kind, "failed")
    compare(folder({ state: "idle", needTotalItems: 3, pullErrors: 2 }).items, 2)
    compare(folder({ state: "error" }).kind, "stopped")
    compare(folder(null).kind, "unknown")
    compare(folder({ state: "syncing" }, { paused: true }).kind, "paused")
  }

  function test_percent() {
    var row = folder({ state: "syncing", globalBytes: 200, needBytes: 50, needTotalItems: 1 })
    compare(row.kind, "syncing")
    compare(row.percent, 75)
    compare(Model.percent(1e6, 1, 1), 99)
    compare(Model.percent(100, 0, 1), 99)
    compare(Model.percent(100, 0, 0), 100)
    compare(Model.percent("junk", -4, NaN), 100)
  }

  function test_devices() {
    var config = { deviceID: "AAAAAAA-BBBBBBB", name: "" }
    compare(Model.deviceRow(config, null, null).name, "AAAAAAA")
    compare(Model.deviceRow(config, { connected: false }).kind, "disconnected")
    compare(Model.deviceRow(config, { connected: true }, { needItems: 0 }).kind, "connected")
    compare(Model.deviceRow(config, { connected: true }, { needItems: 1, globalBytes: 4, needBytes: 1 }).percent, 75)
    compare(Model.otherDevices([{ deviceID: "me" }, { deviceID: "you" }, null], "me").length, 1)
  }

  function test_overall() {
    function rows(kinds) { return kinds.map(function(kind) { return { kind: kind } }) }
    compare(Model.overall([], []), "empty")
    compare(Model.overall(rows(["idle"]), []), "empty")
    compare(Model.overall(rows(["stopped"]), []), "problem")
    compare(Model.overall(rows(["idle"]), rows(["disconnected"])), "idle")
    compare(Model.overall(rows(["idle"]), rows(["paused"])), "paused")
    compare(Model.overall(rows(["idle", "syncing"]), rows(["connected"])), "syncing")
    compare(Model.overall(rows(["idle"]), rows(["syncing"])), "syncing")
    compare(Model.overall(rows(["syncing", "failed"]), rows(["connected"])), "problem")
  }

  function test_untrusted_names() {
    compare(Model.cleanName("a\n\u202eb\u0000", ""), "a b")
    compare(Model.cleanName(new Array(500).join("x"), "").length, Model.MAX_NAME)
    compare(Model.cleanName("  ", "id"), "id")
    compare(Model.list(new Array(200).fill({})).length, Model.MAX_ROWS)
  }

  function test_api_key() {
    compare(Model.apiKey("<gui><apikey>abcDEF-1_2</apikey></gui>"), "abcDEF-1_2")
    compare(Model.apiKey("<apikey>a\r\nX: y</apikey>"), "")
    compare(Model.apiKey(""), "")
  }

  // Markup in a name is kept as text, and every Text that shows one is PlainText.
  function test_markup_stays_text() {
    var markup = "<img src=\"https://example.invalid/t\">"
    compare(Model.cleanName(markup, ""), markup)
    var files = ["../PlainText.qml", "../StatusRow.qml", "../StatusCard.qml", "../BarWidget.qml"]
    for (var i = 0; i < files.length; i++) {
      var xhr = new XMLHttpRequest()
      xhr.open("GET", Qt.resolvedUrl(files[i]), false)
      xhr.send()
      verify(xhr.responseText.length > 0, files[i] + " was read")
      if (i === 0) verify(xhr.responseText.indexOf("textFormat: Text.PlainText") !== -1)
      else verify(!/(^|\s)Text \{/.test(xhr.responseText), files[i] + " has a bare Text")
    }
  }
}
