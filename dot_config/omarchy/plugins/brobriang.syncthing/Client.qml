import QtQuick
import Quickshell
import qs.Commons as Commons
import "Model.js" as Model

// Talks to the local Syncthing. Rather than polling, it leaves one request
// open on Syncthing's event stream and re-reads the state when something
// happens. A timer runs only while Syncthing can't be reached.
Item {
  id: root

  property bool live: true
  property string baseUrl: "http://127.0.0.1:8384"
  property string configPath: Quickshell.env("HOME") + "/.local/share/syncthing/config/config.xml"
  property var snapshot: Model.blank("connecting")
  property bool acting: false
  property bool actionFailed: false

  readonly property string apiKey: Model.apiKey(configFile.text)
  readonly property int maxResponse: 4 * 1024 * 1024
  readonly property string eventTypes: "StateChanged,FolderSummary,FolderCompletion,FolderErrors,FolderPaused,"
    + "FolderResumed,ConfigSaved,DeviceConnected,DeviceDisconnected,DevicePaused,DeviceResumed"

  // Answers from before the last restart() carry an older number and are dropped.
  property int generation: 0
  property bool refreshing: false
  property bool refreshAgain: false
  property var openRequests: []
  property var eventRequest: null

  visible: false

  onApiKeyChanged: Qt.callLater(restart)
  onLiveChanged: Qt.callLater(restart)
  onBaseUrlChanged: Qt.callLater(restart)
  Component.onCompleted: Qt.callLater(restart)
  Component.onDestruction: stop()

  function stop() {
    generation++
    var requests = openRequests
    if (eventRequest) requests = requests.concat([eventRequest])
    openRequests = []
    eventRequest = null
    refreshing = false
    refreshAgain = false
    acting = false
    refreshDeadline.stop()
    eventDeadline.stop()
    settle.stop()
    retry.stop()
    for (var i = 0; i < requests.length; i++) requests[i].abort()
  }

  function restart() {
    stop()
    if (!live) return
    if (apiKey === "") { lost(); return }
    listen(0)
    refresh()
  }

  function lost() {
    stop()
    snapshot = Model.blank("offline")
    if (live) retry.restart()
  }

  // done(data) gets the parsed answer, or null when the request failed.
  function request(method, path, done) {
    var started = generation
    var xhr = new XMLHttpRequest()
    xhr.onreadystatechange = function() {
      if (xhr.readyState !== XMLHttpRequest.DONE || started !== root.generation) return
      var data = null
      if (xhr.status === 200 && xhr.responseText.length <= root.maxResponse) {
        try { data = JSON.parse(xhr.responseText || "{}") } catch (e) { data = method === "POST" ? ({}) : null }
      }
      done(data)
    }
    xhr.open(method, baseUrl + path)
    xhr.setRequestHeader("X-API-Key", apiKey)
    xhr.send()
    return xhr
  }

  // Runs GETs together; done(results) gets their answers in order.
  function getAll(paths, done) {
    var results = []
    var left = paths.length
    if (left === 0) { done(results); return }
    paths.forEach(function(path, index) {
      var xhr = request("GET", path, function(data) {
        results[index] = data
        root.openRequests = root.openRequests.filter(function(open) { return open !== xhr })
        if (--left === 0) done(results)
      })
      root.openRequests = root.openRequests.concat([xhr])
    })
  }

  function listen(since) {
    eventDeadline.restart()
    eventRequest = request("GET", "/rest/events?limit=1&timeout=60&since=" + since + "&events=" + eventTypes, function(events) {
      if (!Array.isArray(events)) { root.lost(); return }
      var last = events.length > 0 ? Model.count(events[events.length - 1].id) : since
      if (events.length > 0) settle.start()
      root.listen(last)
    })
  }

  function refresh() {
    if (refreshing) { refreshAgain = true; return }
    refreshing = true
    refreshDeadline.restart()
    getAll(["/rest/config/folders", "/rest/config/devices", "/rest/system/connections", "/rest/system/status"], function(base) {
      if (base.indexOf(null) !== -1) { root.lost(); return }
      var folders = Model.list(base[0])
      var devices = Model.otherDevices(base[1], base[3].myID)
      var connections = base[2].connections || {}
      var activeFolders = folders.filter(function(folder) { return folder.paused !== true })
      var online = devices.filter(function(device) {
        return connections[device.deviceID] && connections[device.deviceID].connected === true
      })
      var paths = activeFolders.map(function(folder) { return "/rest/db/status?folder=" + encodeURIComponent(folder.id) })
        .concat(online.map(function(device) { return "/rest/db/completion?device=" + encodeURIComponent(device.deviceID) }))
      root.getAll(paths, function(details) {
        var statuses = {}
        var completions = {}
        activeFolders.forEach(function(folder, i) { statuses[folder.id] = details[i] })
        online.forEach(function(device, i) { completions[device.deviceID] = details[activeFolders.length + i] })
        root.snapshot = Model.snapshot(folders, devices, connections, statuses, completions)
        refreshDeadline.stop()
        root.refreshing = false
        if (root.refreshAgain) { root.refreshAgain = false; settle.start() }
      })
    })
  }

  function setPaused(paused) {
    if (acting || !live) return
    acting = true
    actionFailed = false
    request("POST", paused ? "/rest/system/pause" : "/rest/system/resume", function(data) {
      root.acting = false
      root.actionFailed = data === null
      root.refresh()
    })
  }

  Commons.WatchedFile { id: configFile; path: root.configPath }

  // Events come in bursts; read once per burst, at most once a second.
  Timer { id: settle; interval: 1000; onTriggered: root.refresh() }
  Timer { id: refreshDeadline; interval: 15000; onTriggered: root.lost() }
  Timer { id: eventDeadline; interval: 75000; onTriggered: root.lost() }
  Timer {
    id: retry
    interval: 10000
    onTriggered: { configFile.reread(); root.restart() }
  }
}
