import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "NotificationModel.js" as NotificationModel

// Backing store for the notch's own notification history card (Column 3
// of the Widgets dashboard -- see DashboardContent.qml). Originally
// attached to Omarchy's own first-party omarchy.notifications service
// in-process (approach studied from BitYoungjae/byj-omarchy-notifications,
// MIT), adding a read flag per notification and a backlog deeper than
// the 10 entries its own history directory retains.
//
// ruixen-shell issue #42/#38: Omarchy v4.0.3 restricts
// shell.firstPartyServiceFor() to a fixed allowlist, and only for a
// plugin declaring manifest kind "bar" -- ruixen.notch (kind:
// ["overlay","service"]) was never going to have bar capabilities to
// use it even for "omarchy.notifications", which IS nominally in that
// allowlist. Reading the real service's own on-disk state (rather than
// the in-process popupModel) is the ingestion path instead.
//
// Issue #116: that on-disk shape changed in Omarchy 4.5+. Re-verified
// directly against /usr/share/omarchy/shell/plugins/notifications/
// Store.js on the real 4.6.1 install: there is no longer a per-
// notification file at all. live.json (rows currently on screen) and
// history.json (closed rows) are each one JSON array under
// omarchyStateDir, watched directly rather than sweeping two
// directories on a timer -- each row already carries its own stable
// `key` now (Store.js's own identity), so a row read while live and
// the same one later read out of history still collapse onto one
// entry, same as before, just without this store having to synthesize
// that key itself anymore (see NotificationModel.js's entryFromRow).
//
// Deliberate scope difference from the BitYoungjae project this was
// studied from: no toast-outliving click-through. Its
// LiveNotifications.qml keeps a notification "open" at the sender past
// its own toast by swapping in stand-in objects inside the first-party
// service's private internals (liveRefs, popupModel, refreshPopup,
// ...) so a row click can still run a sender's exact default action
// minutes later -- those are undocumented internals, not a public API,
// and were already the one part of that approach genuinely likely to
// break on some future Omarchy release (this v4.0.3 pass is exactly
// that break). This service instead reads two things every real
// service here already treats as safe, ordinary data: an action
// toast's own execArgv role (written into the plain snapshot, no live
// object involved), and Omarchy's own omarchy-hyprland-focus-app for
// bringing the sender's window forward.
Item {
  id: service

  // Injected by Overlay.qml, same as every other service reference
  // this plugin already threads through (mediaService, etc) -- kept
  // even though nothing here calls shell.firstPartyServiceFor() any
  // more, in case a future need for shell.appLibrary/etc arises here.
  property var shell: null

  readonly property string home: Quickshell.env("HOME")
  // Flat under ~/.local/state/ruixen/, matching every other piece of
  // state this plugin already keeps there (launcher-favorites.json,
  // avatar.json, animation-profile) rather than a second, plugin-named
  // subdirectory.
  readonly property string storePath: home + "/.local/state/ruixen/notifications-store.json"

  // The real Omarchy notifications service's own on-disk state (see
  // this file's own header comment for the Omarchy 4.5+ shape this
  // reads now).
  readonly property string omarchyStateDir: home + "/.local/state/omarchy/notifications/"
  readonly property string liveFile: omarchyStateDir + "live.json"
  readonly property string historyFile: omarchyStateDir + "history.json"

  // The first-party history.json itself is capped at 100 rows
  // (Store.js's own HISTORY_LIMIT) and retained only 24 hours
  // (RETENTION_HOURS); this is the reason the card can show more, and
  // for longer, than that.
  readonly property int retention: 200

  // Newest-first plain snapshots -- never the live Notification objects
  // themselves, which die with their sender.
  property var entries: []

  readonly property int unreadCount: {
    var n = 0
    for (var i = 0; i < entries.length; i++) if (entries[i].unread) n++
    return n
  }

  // Notifications cleared out of the card. The first-party history is
  // left as it is -- not this plugin's state to wipe -- so a watermark
  // is what tells "already cleared" from "not seen yet" apart; without
  // it, ingest would read a cleared notification straight
  // back in.
  property double clearedBefore: 0

  // Keys dismissed one at a time via the card's own per-row "x"
  // (forgetOne below) -- clearedBefore's single watermark only covers
  // "everything older than X" (clearAll), not "this one specific
  // entry while its neighbors stay", so a dismissed key needs its own
  // record. Without this, the next change to either on-disk file would
  // re-ingest it and silently bring a dismissed row right back.
  property var forgottenKeys: []

  function entryFor(key) {
    var k = String(key || "")
    for (var i = 0; i < entries.length; i++) if (entries[i].key === k) return entries[i]
    return null
  }

  // ------------------------------------------------------------- ingest

  // Fold a batch of freshly-read entries into the store. An entry
  // already known keeps its own read flag -- a sweep must never
  // resurrect something already read -- but still picks up an edit the
  // sender made in place (a download's percentage, say).
  function absorb(incoming) {
    if (!incoming || incoming.length === 0) return

    var next = entries.slice()
    var index = ({})
    for (var i = 0; i < next.length; i++) index[next[i].key] = i
    var forgotten = ({})
    for (var f = 0; f < service.forgottenKeys.length; f++) forgotten[service.forgottenKeys[f]] = true

    var changed = false
    for (var j = 0; j < incoming.length; j++) {
      var entry = incoming[j]
      if (!entry || entry.timestamp <= service.clearedBefore) continue
      if (forgotten[entry.key]) continue

      var at = index[entry.key]
      if (at === undefined) {
        next.push(entry)
        index[entry.key] = next.length - 1
        changed = true
      } else if (NotificationModel.entryChanged(next[at], entry)) {
        entry.unread = next[at].unread
        next[at] = entry
        changed = true
      }
    }
    if (changed) commit(next)
  }

  function commit(list) {
    entries = NotificationModel.normalize(list, retention)
    scheduleSave()
  }

  // No more in-process popup model to be told about arrivals through,
  // and (issue #116) no more directory to sweep on a timer either --
  // live.json/history.json are watched directly, each independently.
  //
  // Counting whatever was already on the machine before this service
  // ever ran as unread would hand a brand-new install a badge no one
  // earned, so each file's own very first load is absorbed as already
  // read instead -- tracked per file (not one shared flag) since
  // either one can load first, and both need their own "first load"
  // grace regardless of which arrives first.
  property bool livePrimed: false
  property bool historyPrimed: false

  function ingestLive(raw) {
    var batch = NotificationModel.parseEntries(raw)
    if (!service.livePrimed) {
      for (var i = 0; i < batch.length; i++) batch[i].unread = false
      service.livePrimed = true
    }
    service.absorb(batch)
  }

  function ingestHistory(raw) {
    var batch = NotificationModel.parseEntries(raw)
    if (!service.historyPrimed) {
      for (var i = 0; i < batch.length; i++) batch[i].unread = false
      service.historyPrimed = true
    }
    service.absorb(batch)
  }

  FileView {
    id: liveFileView
    path: service.liveFile
    watchChanges: true
    printErrors: false
    onLoaded: service.ingestLive(text())
    onLoadFailed: service.ingestLive("")
    onFileChanged: reload()
  }

  FileView {
    id: historyFileView
    path: service.historyFile
    watchChanges: true
    printErrors: false
    onLoaded: service.ingestHistory(text())
    onLoadFailed: service.ingestHistory("")
    onFileChanged: reload()
  }

  // ------------------------------------------------------------- read state

  function markRead(key) {
    var k = String(key || "")
    if (!k) return
    var next = entries.slice()
    for (var i = 0; i < next.length; i++) {
      if (next[i].key !== k || !next[i].unread) continue
      var copy = {}
      for (var role in next[i]) copy[role] = next[i][role]
      copy.unread = false
      next[i] = copy
      entries = next
      scheduleSave()
      return
    }
  }

  // Empties the card. The first-party history is left as it is -- its
  // own showHistory replay is not this plugin's to erase -- so the
  // watermark below is what keeps the next ingest from reading it all
  // straight back in. The explicit reload isn't strictly required
  // (nothing on disk actually changed, and absorb() already filters
  // anything at-or-under the new watermark) -- kept so a clear takes
  // effect immediately against whatever is on disk right now, same as
  // this always has, rather than waiting on the next real file change.
  function clearAll() {
    var newest = 0
    for (var i = 0; i < entries.length; i++)
      if (entries[i].timestamp > newest) newest = entries[i].timestamp
    clearedBefore = Math.max(clearedBefore, newest)
    entries = []
    scheduleSave()
    liveFileView.reload()
    historyFileView.reload()
  }

  // Dismisses one specific row -- the card's own per-row "x" -- rather
  // than everything. Recorded in forgottenKeys, not folded into
  // clearedBefore: that single watermark can only say "everything up
  // to here", which would also hide every OTHER entry still sitting
  // between here and the last real clearAll().
  function forgetOne(key) {
    var k = String(key || "")
    if (!k) return
    entries = entries.filter(function(entry) { return entry.key !== k })
    forgottenKeys = NotificationModel.pruneForgottenKeys(forgottenKeys.concat([k]), retention)
    scheduleSave()
  }

  // ------------------------------------------------------------- activation

  // A row click, without the toast-outliving retention this service
  // doesn't take on (see the header comment): an action toast's own
  // execArgv replays exactly like it would have from the toast itself
  // (a plain data field, not a live object); everything else falls
  // back to bringing the sender's own window forward.
  function activate(key) {
    var entry = entryFor(key)
    markRead(key)
    if (!entry) return

    var argv = NotificationModel.parseExecArgv(entry.execArgv)
    if (argv) {
      Util.execArgv(argv)
    } else {
      focusWindow(NotificationModel.focusPatterns(entry))
    }
  }

  function focusWindow(patterns) {
    if (!patterns || patterns.length === 0 || focusProc.running) return
    focusProc.command = ["bash", "-c",
      'for pattern in "$@"; do omarchy-hyprland-focus-app "$pattern" && exit 0; done; exit 1',
      "--"].concat(patterns)
    focusProc.running = true
  }

  Process { id: focusProc; running: false }

  // ------------------------------------------------------------- persistence

  property bool storeLoaded: false

  FileView {
    id: storeFile
    path: service.storePath
    watchChanges: false
    atomicWrites: true
    printErrors: false
    onLoaded: service.loadStore(text(), true)
    // First run: the file does not exist yet. Without this branch the
    // store never counts as loaded, every save stays a no-op, and
    // nothing is ever written.
    onLoadFailed: service.loadStore("", false)
  }

  Timer {
    id: saveTimer
    interval: 400
    repeat: false
    onTriggered: service.flushStore()
  }

  function scheduleSave() {
    if (!service.storeLoaded) return
    saveTimer.restart()
  }

  function loadStore(raw, existed) {
    if (service.storeLoaded) return

    // Only a genuine first run gets the read-everything-as-read grace
    // above; a store that already exists has been tracking read state
    // all along.
    service.livePrimed = existed === true
    service.historyPrimed = existed === true

    var loaded = []
    var watermark = 0
    var forgotten = []
    try {
      var parsed = JSON.parse(String(raw || "").trim() || "{}")
      if (parsed && Array.isArray(parsed.entries)) {
        for (var i = 0; i < parsed.entries.length; i++) {
          var value = parsed.entries[i]
          if (!value || !value.key) continue
          var entry = NotificationModel.entryFromRow(value)
          if (!entry) continue
          entry.key = String(value.key)
          entry.unread = value.unread === true
          loaded.push(entry)
        }
      }
      watermark = Number(parsed && parsed.clearedBefore) || 0
      if (parsed && Array.isArray(parsed.forgottenKeys)) forgotten = parsed.forgottenKeys
    } catch (e) {
      console.warn("ruixen.notch: notification store parse failed:", e)
    }

    service.clearedBefore = watermark
    service.forgottenKeys = NotificationModel.pruneForgottenKeys(forgotten, service.retention)
    // A notification can land in the tick between startup and this
    // read finishing; folding what is already in memory in keeps it.
    service.entries = NotificationModel.normalize(loaded.concat(service.entries), service.retention)
    service.storeLoaded = true

    // Pick up whatever arrived while the shell was not running --
    // liveFileView/historyFileView are already loading on their own by
    // this point (their path is set directly, not deferred), so this
    // is a belt-and-braces reload rather than the only trigger; their
    // own onFileChanged handles everything from here on.
    liveFileView.reload()
    historyFileView.reload()
  }

  function flushStore() {
    storeFile.setText(JSON.stringify({
      version: 1,
      clearedBefore: service.clearedBefore,
      forgottenKeys: service.forgottenKeys,
      entries: service.entries
    }) + "\n")
  }

  Process {
    id: ensureDirProc
    command: ["mkdir", "-p", service.home + "/.local/state/ruixen"]
    running: false
  }

  Component.onCompleted: {
    ensureDirProc.running = true
    // Give mkdir a tick before the read; FileView reports a missing
    // file through onLoadFailed, which loadStore already handles.
    Qt.callLater(function() { storeFile.reload() })
  }
}
