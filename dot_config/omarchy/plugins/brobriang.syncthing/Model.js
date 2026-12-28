.pragma library

// Turns Syncthing's REST answers into what the widget shows. Pure functions,
// tested by tests/tst_model.qml.

var MAX_ROWS = 50
var MAX_NAME = 80

// Folder labels and device names can come from other people's devices: drop
// control and text-direction characters and bound the length.
function cleanName(value, fallback) {
  var text = String(value === undefined || value === null ? "" : value)
    .slice(0, 1000)
    .replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]/g, " ")
    .replace(/\s+/g, " ").trim()
  if (text.length > MAX_NAME) text = text.slice(0, MAX_NAME - 1) + "…"
  return text || fallback || ""
}

function count(value) {
  var number = Math.floor(Number(value))
  return isFinite(number) && number > 0 ? number : 0
}

function list(value) {
  return Array.isArray(value)
    ? value.filter(function(item) { return item && typeof item === "object" }).slice(0, MAX_ROWS) : []
}

function apiKey(xml) {
  var match = /<apikey>([A-Za-z0-9_-]{1,256})<\/apikey>/.exec(String(xml || ""))
  return match ? match[1] : ""
}

// Whole percent done, holding at 99 until nothing is left.
function percent(total, need, needItems) {
  total = count(total)
  need = Math.min(count(need), total)
  if (need === 0 && count(needItems) === 0) return 100
  if (total === 0) return 0
  return Math.min(99, Math.floor((total - need) / total * 100))
}

function folderRow(config, answer) {
  var row = { name: cleanName(config.label, cleanName(config.id, "?")), kind: "unknown", percent: 0, items: 0 }
  if (config.paused === true) {
    row.kind = "paused"
    return row
  }
  if (!answer || typeof answer !== "object") return row

  var phase = String(answer.state || "")
  var needed = count(answer.needTotalItems)
  var failed = Math.max(count(answer.errors), count(answer.pullErrors))
  row.percent = percent(answer.globalBytes, answer.needBytes, needed)
  if (phase === "error" || answer.error) row.kind = "stopped"
  else if (phase === "syncing" || phase === "sync-preparing") row.kind = "syncing"
  else if (failed > 0) { row.kind = "failed"; row.items = failed }
  else if (phase === "scanning") row.kind = "scanning"
  else if (/-waiting$/.test(phase)) row.kind = "waiting"
  else if (needed > 0) { row.kind = "behind"; row.items = needed }
  else if (phase === "idle" || phase === "cleaning") row.kind = "idle"
  return row
}

function deviceRow(config, connection, completion) {
  var row = { name: cleanName(config.name, cleanName(config.deviceID, "?").slice(0, 7)), kind: "disconnected", percent: 0, items: 0 }
  if (config.paused === true) row.kind = "paused"
  else if (connection && connection.connected === true) {
    row.kind = "connected"
    if (completion && (count(completion.needItems) > 0 || count(completion.needDeletes) > 0)) {
      row.kind = "syncing"
      row.percent = percent(completion.globalBytes, completion.needBytes, 1)
    }
  }
  return row
}

// The local device is in the config like any other.
function otherDevices(devices, myId) {
  return list((Array.isArray(devices) ? devices : []).filter(function(device) {
    return device && device.deviceID !== myId
  }))
}

function overall(folders, devices) {
  function any(rows, kinds) {
    return rows.some(function(row) { return kinds.indexOf(row.kind) !== -1 })
  }
  if (any(folders, ["stopped", "failed"])) return "problem"
  if (folders.length === 0 || devices.length === 0) return "empty"
  if (devices.every(function(row) { return row.kind === "paused" })) return "paused"
  if (folders.every(function(row) { return row.kind === "paused" })) return "paused"
  if (any(folders, ["syncing"]) || any(devices, ["syncing"])) return "syncing"
  return "idle"
}

function blank(status) {
  return { status: status, folders: [], devices: [], allPaused: false }
}

// statuses and completions are keyed by folder and device id.
function snapshot(folders, devices, connections, statuses, completions) {
  var folderRows = folders.map(function(folder) { return folderRow(folder, statuses[folder.id]) })
  var deviceRows = devices.map(function(device) {
    return deviceRow(device, connections[device.deviceID], completions[device.deviceID])
  })
  return {
    status: overall(folderRows, deviceRows),
    folders: folderRows,
    devices: deviceRows,
    allPaused: deviceRows.length > 0 && deviceRows.every(function(row) { return row.kind === "paused" })
  }
}
