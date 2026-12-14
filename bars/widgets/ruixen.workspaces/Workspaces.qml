import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

// GNOME/Ubuntu-style workspace switcher -- small dots for inactive
// workspaces, the focused one stretching into a wider horizontal pill,
// instead of the real omarchy.workspaces' numbered digits. Per direct
// request ("swap from digits to like the linux kinda one with the dots
// and bar... i think it will look better more softer").
//
// Reads the exact same real data/dispatch mechanism as
// omarchy.workspaces (confirmed by reading that file directly, now
// against the tagged omacom/omarchy v4.6.1 source since 4.5+ changed
// it -- see the per-monitor block logic below) -- Quickshell.Hyprland's
// own monitor/workspace bindings and Hyprland.dispatch() to focus. Own
// plugin, not an edit to that file, because omarchy.workspaces is
// Omarchy-owned (wiped on every omarchy-update, never a customization
// target per this project's own standing rule) -- the underlying logic
// didn't need reinventing, just a different rendering of the same
// state.
BarWidget {
  id: root
  moduleName: "ruixen.workspaces"

  // White-theme-only override for the focused pill (see its own color
  // binding below) -- direct report after shipping that hardcoded
  // everywhere: "i switch backed to aura and the workspace slider is
  // stuck on white now... it should still be accent color from theme
  // except for that white theme." Watches the same plain-slug state
  // file `omarchy theme current` itself reads
  // (~/.local/state/omarchy/current/theme.name), not colors.toml's own
  // mode -- Rose Pine is dark-mode but shares White's own low-contrast-
  // accent-on-black-pill problem, but nothing else reported that one
  // broken yet, so this stays scoped to the one theme actually reported
  // instead of guessing at a second.
  property string themeSlug: "unknown"
  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme.name"
    watchChanges: true
    printErrors: false
    onLoaded: root.themeSlug = text().trim()
    onLoadFailed: root.themeSlug = "unknown"
    onFileChanged: reload()
  }

  // Omarchy 4.5+ gives each monitor its own block of 10 workspace IDs
  // (monitor 1 = 1-10, monitor 2 = 11-20, ...), tracked in a state file
  // keyed by connector name -- confirmed directly against the real
  // tagged source (omacom/omarchy v4.6.1 shell/plugins/bar/widgets/
  // Workspaces.qml) as part of issue #116. Everything below mirrors
  // that file's own block/slot logic, still rendering through our own
  // dot/pill visuals (unchanged) rather than its digit/glyph ones.
  //
  // root.blocks starts empty on any host that hasn't written this file
  // yet (4.0.x, or 4.5+ before Omarchy's own workspace-block script has
  // run once) -- block resolution then falls back to deriving a block
  // from whatever workspace is actually active, which lands on block 0
  // for a plain 1-10 single-block setup, i.e. today's exact behavior.
  // That fallback is what keeps this safe to test against the current
  // 4.0.6 install on this branch, before the real update runs.
  readonly property var monitor: {
    var window = root.QsWindow ? root.QsWindow.window : null
    var screen = window ? window.screen : null
    return screen ? Hyprland.monitorFor(screen) : Hyprland.focusedMonitor
  }
  readonly property string monitorName: root.monitor ? root.monitor.name : ""

  property var blocks: ({})

  function readBlocks(text) {
    var next = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    }
    root.blocks = next
  }

  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readBlocks(text())
    onLoadFailed: root.readBlocks("")
  }

  function blockOf(id) { return Math.floor((id - 1) / 10) }
  function slotOf(id) { return (id - 1) % 10 + 1 }

  function activeWorkspaceId() {
    return root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : -1
  }

  readonly property int block: {
    var mapped = root.blocks[root.monitorName]
    if (mapped !== undefined) return mapped
    var active = root.activeWorkspaceId()
    return active > 0 ? root.blockOf(active) : 0
  }

  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      if (values[i].id === id) return values[i]
    }
    return null
  }

  // Same padding-to-5 as before, but relative to this monitor's own
  // block -- plus any of ITS OWN remaining workspaces beyond 5, plus
  // (new) "guest" workspaces: ones that belong to another block but are
  // currently showing on this monitor (e.g. a monitor unplugged mid-
  // session, its workspaces folded onto this one). Previously any id
  // above 10 was silently dropped entirely -- also fixed by this, not
  // just a multi-monitor concern.
  function workspaceIds() {
    var base = root.block * 10
    var ids = [base + 1, base + 2, base + 3, base + 4, base + 5]
    var guests = []
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id <= 0) continue
      if (root.blockOf(id) === root.block) {
        if (ids.indexOf(id) === -1) ids.push(id)
      } else if (values[i].monitor && values[i].monitor.name === root.monitorName) {
        guests.push(id)
      }
    }
    ids.sort(function(left, right) { return left - right })
    guests.sort(function(left, right) { return left - right })
    return ids.concat(guests)
  }

  // Same-block switch uses Omarchy's own slot-based dispatcher (keeps
  // Hyprland's per-monitor numbering intact); anything else -- a guest,
  // or any host where root.blocks never populated -- addresses the
  // workspace by its real global id exactly as this always has.
  function focusWorkspace(id) {
    if (Object.keys(root.blocks).length > 0 && root.blockOf(id) === root.block) {
      Hyprland.dispatch("o.workspaces.focus(" + root.slotOf(id) + ", \"" + root.monitorName + "\")")
    } else {
      Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + id + "\" })")
    }
  }

  // Scroll-to-switch: direction -1 steps to the previous workspace in the
  // list, +1 to the next, wrapping at either end. Same angleDelta.y sign
  // convention as ruixen.media's scroll-to-skip (positive/scroll-up ->
  // previous, negative/scroll-down -> next).
  function cycleWorkspace(direction) {
    var ids = root.workspaceIds()
    if (ids.length === 0) return
    var idx = ids.indexOf(root.activeWorkspaceId())
    if (idx === -1) idx = 0
    var next = (idx + direction + ids.length) % ids.length
    root.focusWorkspace(ids[next])
  }

  // Quickshell credits every workspace switch to the focused monitor
  // (the event itself doesn't say which monitor switched) and misses
  // the workspace a monitor falls back to when its own moves away --
  // same gap the native widget's own comment describes. Ask Hyprland
  // directly after any event that could leave our own monitor/block
  // reads stale, rather than trusting the bindings to have caught up.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "configreloaded" || name === "moveworkspacev2" || name === "changeworkspaceid"
        || (name === "workspacev2" && root.monitor !== null && root.monitor.focused)) {
        Hyprland.refreshMonitors()
        Hyprland.refreshWorkspaces()
      }
    }
  }

  // The one resolved color for "active, or has real content" -- see
  // its own call site's comment for the White-theme override reasoning.
  readonly property color focusedColor: root.themeSlug === "white" ? root.bar.barForeground : Color.accent

  // Dot/pill geometry -- classic GNOME Shell look: small round dots,
  // the focused one stretches into a horizontal capsule instead of
  // just changing color or swapping a glyph.
  // Grown 8->11 / 20->30 / 6->9, plus real side padding added (was
  // relying entirely on Bar.qml's own workspacesPill outer inset) --
  // per direct feedback ("a bit compact... bigger fat bar and some
  // side padding to the start and end").
  readonly property int dotSize: 11
  readonly property int pillWidth: 30
  readonly property int itemSpacing: 9
  readonly property int sidePadding: 8

  implicitWidth: row.implicitWidth + sidePadding * 2
  implicitHeight: row.implicitHeight

  Row {
    id: row
    anchors.centerIn: parent
    spacing: root.itemSpacing

    Repeater {
      model: root.workspaceIds()

      Item {
        id: indicator
        required property int modelData

        readonly property var workspace: root.workspaceById(modelData)
        readonly property bool occupied: workspace !== null && workspace.toplevels.values.length > 0
        readonly property bool focused: root.activeWorkspaceId() === modelData

        width: focused ? root.pillWidth : root.dotSize
        height: root.dotSize
        anchors.verticalCenter: parent.verticalCenter

        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Rectangle {
          anchors.fill: parent
          radius: height / 2
          // Direct follow-up: "we are using the accent color, and then
          // white and grey for the round one, we dont need that... the
          // accent wide is the active, accent dots can be opened but
          // not focus, and then for the inactive... muted accent" --
          // moved off root.bar.barForeground (a theme-neutral
          // readable-on-this-surface white/grey, see the removed
          // comment below for why that existed) onto the theme's own
          // accent at three strengths instead: full for focused/
          // occupied, a muted (low-alpha) tint for genuinely empty.
          // Checked directly: this design system (Commons/Color.qml)
          // has no "secondary" token at all, only foreground/background/
          // accent/urgent/muted -- a muted accent is the real,
          // theme-tuned answer here, not a guessed-at color nothing
          // actually sets per theme.
          //
          // root.focusedColor (below) is the single resolved color for
          // "this represents the active workspace, or a workspace with
          // real content" -- occupied dots now share it outright rather
          // than their own separate token, so focused/occupied always
          // agree. Still gets its own White-theme-specific override
          // rather than accent everywhere -- Color.accent reads as a
          // muted grey on White specifically (#6e6e6e); everywhere
          // else, accent is each theme's own deliberate "pop" color and
          // should stay exactly that. Empty dots are that SAME resolved
          // color at a low alpha, not a different hue entirely -- keeps
          // all three states reading as one coherent accent family
          // instead of mixing in a theme-neutral grey.
          color: indicator.focused || indicator.occupied
            ? root.focusedColor
            : Qt.rgba(root.focusedColor.r, root.focusedColor.g, root.focusedColor.b, 0.35)
          opacity: indicator.focused ? 1 : (indicator.occupied ? 0.85 : 1)
          Behavior on color { ColorAnimation { duration: 180 } }
          Behavior on opacity { NumberAnimation { duration: 180 } }
        }

        MouseArea {
          anchors.fill: parent
          // Small dots need a much bigger real hit target than their
          // own visual size -- same -N margin pattern used throughout
          // this project's other small-icon click targets.
          anchors.margins: -6
          cursorShape: Qt.PointingHandCursor
          onClicked: root.focusWorkspace(indicator.modelData)
        }
      }
    }
  }

  // Wheel -> switch workspace. A wheel-only MouseArea laid over the whole
  // pill as a sibling of Row, declared after it so it sits on top, but
  // acceptedButtons: NoButton means it takes no presses -- the dots'
  // own MouseAreas underneath still get every click. Same pattern as
  // ShelfContent.qml's stripWheel.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.NoButton
    onWheel: (wheel) => {
      var dy = wheel.angleDelta.y + wheel.pixelDelta.y
      if (dy === 0) return
      root.cycleWorkspace(dy > 0 ? -1 : 1)
    }
  }
}
