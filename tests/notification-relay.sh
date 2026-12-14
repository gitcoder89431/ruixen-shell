#!/usr/bin/env bash
# Covers the ruixen-shell issue #42/#38 fix: Omarchy v4.0.3 restricts
# shell.firstPartyServiceFor() to a fixed 4-item allowlist of Omarchy's
# own services, and only for the plugin declaring manifest kind "bar" --
# ruixen.notch (kind: ["overlay","service"]) was never going to have bar
# capabilities to use it even for "omarchy.notifications", which IS
# nominally in that allowlist.
#
# Verified directly against
# /usr/share/omarchy/shell/plugins/notifications/Service.qml (not
# guessed): DND is persisted at ~/.local/state/omarchy/notifications.json
# ({"version":3,"dnd":bool}, atomicWrites: true) and controlled through
# the real "notifications" IpcHandler target's own dndState/toggleDnd/
# setDnd/isDnd functions; every notification the real service shows or
# silences is mirrored to a plain single-line JSON file, one per live
# on-screen popup directly under ~/.local/state/omarchy/notifications/,
# moved into its history/ subdirectory the moment it leaves the screen.
#
# DND now reads that state file directly (FileView, watchChanges: true,
# same pattern as the stay-awake flag file in issue #43) and toggles via
# the real IPC target.
#
# Issue #116: Omarchy 4.5+ changed the on-disk shape those per-popup
# files lived in (confirmed against the real 4.6.1 install's own
# /usr/share/omarchy/shell/plugins/notifications/Store.js) -- there is
# no longer a per-notification file or a history/ subdirectory at all.
# live.json (on-screen rows) and history.json (closed rows) are each one
# JSON array under the same state dir, each watched directly via its own
# FileView rather than swept on a timer, reusing a single
# NotificationModel.parseEntries() parser for both.
#
# Static QML checks only, plus the JS model's own existing test coverage
# (js-model-tests.sh already exercises NotificationModel.js). Live
# end-to-end verification of the original issue #42/#38 fix (DND toggle
# via the real IPC target reflected in ~2s through the watched file; a
# real notify-send notification ingested within one sweep) was done
# manually against the actual 4.0.2 install that session -- not repeated
# here since it needs a live notification to arrive, not something a CI
# fixture can synthesize cheaply. The #116 re-verification needs the
# same kind of live check against the real 4.6.1 install.
set -Eeuo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd -- "$script_dir/.." && pwd)"
overlay_qml="$repo_dir/bars/widgets/ruixen.notch/Overlay.qml"
# The collapsed bell click and DashboardContent's own instantiation
# are window content now -- see NotchWindow.qml's own header.
notch_window_qml="$repo_dir/bars/widgets/ruixen.notch/NotchWindow.qml"
dashboard_qml="$repo_dir/bars/widgets/ruixen.notch/DashboardContent.qml"
service_qml="$repo_dir/bars/widgets/ruixen.notch/NotificationService.qml"

pass=0
fail_count=0
check() {
  local desc="$1" got="$2" want="$3"
  if [[ "$got" == "$want" ]]; then
    printf 'ok   - %s\n' "$desc"
    pass=$((pass + 1))
  else
    printf 'FAIL - %s\n       got:  %s\n       want: %s\n' "$desc" "$got" "$want"
    fail_count=$((fail_count + 1))
  fi
}

# --- no leftover restricted API calls -----------------------------------

check "Overlay.qml has no leftover firstPartyServiceFor(\"omarchy.notifications\") call" \
  "$(grep -c 'firstPartyServiceFor("omarchy\.notifications")' "$overlay_qml" || true)" "0"
check "NotificationService.qml has no leftover firstPartyServiceFor(\"omarchy.notifications\") call, not even in a comment" \
  "$(grep -c 'firstPartyServiceFor("omarchy\.notifications")' "$service_qml" || true)" "0"
check "NotificationService.qml has no leftover source.popupModel read" \
  "$(grep -c 'source\.popupModel' "$service_qml" || true)" "0"
check "DashboardContent.qml has no leftover notificationService prop" \
  "$(grep -c 'property var notificationService' "$dashboard_qml" || true)" "0"

# --- DND: real on-disk state file, watched reactively -------------------

# "2" -- once in this migration's own explanatory comment, once in the
# real FileView path.
check "Overlay.qml watches the real Omarchy notifications settings file" \
  "$(grep -c '\.local/state/omarchy/notifications\.json' "$overlay_qml")" "2"
check "the DND FileView watches for live changes (an external toggle reflects immediately)" \
  "$(grep -A5 'id: dndStateFile' "$overlay_qml" | grep -c 'watchChanges: true')" "1"
check "DND is parsed from the real {version,dnd} shape, not guessed" \
  "$(grep -c 'parsed\.dnd === true' "$overlay_qml")" "1"
check "a load failure defaults dnd to false rather than leaving it stale" \
  "$(grep -c 'onLoadFailed: root\.dnd = false' "$overlay_qml")" "1"

# --- DND control: the real IPC target -----------------------------------

check "the collapsed bell toggles DND via the real IPC target" \
  "$(grep -c 'notchRoot\.sendDndAction("toggleDnd")' "$notch_window_qml")" "1"
check "the dashboard card's own bell also toggles DND via the passthrough" \
  "$(grep -c 'root\.sendDndAction("toggleDnd")' "$dashboard_qml")" "1"
check "sendDndAction calls the real \"notifications\" IPC target, not a first-party service handle" \
  "$(grep -c 'command = \["omarchy-shell", "notifications", String(action)\]' "$overlay_qml")" "1"
check "DashboardContent.qml threads sendDndAction down instead of a raw service handle" \
  "$(grep -c 'property var sendDndAction: null' "$dashboard_qml")" "1"
check "Overlay.qml passes sendDndAction to DashboardContent" \
  "$(grep -c 'sendDndAction: panel\.notchRoot\.sendDndAction' "$notch_window_qml")" "1"

# --- history/entries: real on-disk files, watched directly (issue #116) -

check "NotificationService.qml reads the real notifications state dir" \
  "$(grep -c 'omarchyStateDir: home + "/\.local/state/omarchy/notifications/"' "$service_qml")" "1"
check "NotificationService.qml reads the real live.json file, not the old per-popup directory" \
  "$(grep -c 'liveFile: omarchyStateDir + "live\.json"' "$service_qml")" "1"
check "NotificationService.qml reads the real history.json file, not the old history/ subdirectory" \
  "$(grep -c 'historyFile: omarchyStateDir + "history\.json"' "$service_qml")" "1"
check "no leftover historyDir (the old history/ subdirectory no longer exists on 4.5+)" \
  "$(grep -c 'historyDir' "$service_qml" || true)" "0"
check "no leftover directory-sweep Process (replaced by two watched FileViews)" \
  "$(grep -c 'sweepProc\|sweepNotifications' "$service_qml" || true)" "0"
check "live.json is watched directly for live changes" \
  "$(grep -A5 'id: liveFileView' "$service_qml" | grep -c 'watchChanges: true')" "1"
check "history.json is watched directly for live changes" \
  "$(grep -A5 'id: historyFileView' "$service_qml" | grep -c 'watchChanges: true')" "1"
check "both files are parsed as whole JSON arrays via the shared parseEntries, not per-line" \
  "$(grep -c 'NotificationModel\.parseEntries' "$service_qml")" "2"
check "no leftover doNotDisturb property on NotificationService.qml (DND now lives on Overlay.qml alone)" \
  "$(grep -c 'property.*doNotDisturb\|readonly property bool doNotDisturb' "$service_qml" || true)" "0"

# --- notification row chrome -------------------------------------------

check "DashboardContent.qml renders notification rows through a separate borderless base" \
  "$(grep -c 'id: notificationRowBase' "$dashboard_qml")" "1"
check "DashboardContent.qml gives notification rows the same foreground chrome layer as Kanban cards" \
  "$(grep -c 'id: notificationRowChrome' "$dashboard_qml")" "1"
check "notification row base only enables its drop shadow in theme-surface mode" \
  "$(grep -A8 'id: notificationRowBase' "$dashboard_qml" | grep -c 'layer.enabled: root.themeSurfaceMode')" "1"
check "notification row base shadow uses the same raised-card treatment as Kanban cards" \
  "$(grep -A18 'id: notificationRowBase' "$dashboard_qml" | grep -c 'shadowOpacity: 0.38')" "1"
check "notification row foreground chrome uses the same surface token as the shadow base" \
  "$(grep -A5 'id: notificationRowChrome' "$dashboard_qml" | grep -c 'color: root.dashboardCardSurface')" "1"
check "notification row frame is hidden in theme-surface mode instead of drawing a thick border" \
  "$(grep -A14 'Dark/black mode keeps the old frame' "$dashboard_qml" | grep -c 'visible: !root.themeSurfaceMode')" "1"
# Direct report, live on an installed dark theme: these two used to tint
# toward white whenever themeSurfaceMode was true, full stop -- correct
# for the light Omarchy themes this was tuned against (white reads
# lighter than an already-darkened nested parent), but on a DARK theme
# (textColor itself light) that white tint was the whole visible bug,
# not a lightening effect. Now gated on dashboardNeedsWhiteTint
# (themeSurfaceMode AND textColor reads dark), same
# surfaceLuminance(textColor) < 0.5 branch Kanban's own cardSurface
# fix (Overlay.qml) already uses -- a dark theme falls through to a
# real textColor-tint instead of inheriting the wrong-direction white.
check "nested pills/cards only tint toward white on a light theme (dashboardNeedsWhiteTint), not whenever themeSurfaceMode is on" \
  "$(grep -c 'dashboardNeedsWhiteTint: themeSurfaceMode && dashboardTextLuminance < 0.5' "$dashboard_qml")" "1"
check "dashboardBoardSurface only goes pure white under dashboardNeedsWhiteTint" \
  "$(grep -c 'dashboardBoardSurface: dashboardNeedsWhiteTint ? Qt.rgba(1, 1, 1, 0.5)' "$dashboard_qml")" "1"
check "dashboardCardSurface only goes pure white under dashboardNeedsWhiteTint" \
  "$(grep -c 'dashboardCardSurface: dashboardNeedsWhiteTint' "$dashboard_qml")" "1"
check "dashboardCardSurface falls through to a real textColor-tint on a dark theme, matching Kanban's own cardSurface fix, not dashboardBoardSurface's wrong-direction value" \
  "$(grep -c 'Qt.rgba(textColor.r, textColor.g, textColor.b, 0.055)' "$dashboard_qml")" "1"
check "notification outer panel uses the stronger surface (swapped with its nested pills/cards)" \
  "$(grep -A8 'component PaneFilled' "$dashboard_qml" | grep -c 'color: root.dashboardSurfaceStrong')" "1"
check "calendar outer panel uses the stronger surface (swapped with its nested pills/grid)" \
  "$(grep -A12 'id: calendarPane' "$dashboard_qml" | grep -c 'color: root.dashboardSurfaceStrong')" "1"
check "Accent icon-tone makes inactive quick-control glyphs accent-colored" \
  "$(grep -c 'qt.active ? root.accentForeground : (root.accentDashboardHeaders ? root.accent : root.textColor)' "$dashboard_qml")" "1"
check "Accent icon-tone makes calendar weekday labels accent-colored" \
  "$(grep -c 'root.accentDashboardHeaders ? root.accent : (index === calendarPane.currentDayOfWeek ? root.textColor : root.muted)' "$dashboard_qml")" "1"
check "Accent icon-tone makes in-month calendar dates accent-colored while today stays inverted" \
  "$(grep -c 'parent.parent.modelData.isToday ? root.accentForeground : (parent.parent.modelData.inMonth ? (root.accentDashboardHeaders ? root.accent : root.textColor) : root.muted)' "$dashboard_qml")" "1"
check "Accent icon-tone makes unmuted audio and mic dial glyphs accent-colored" \
  "$(grep -c 'dialRoot.muted ? "#e05252" : (root.accentDashboardHeaders ? root.accent : root.textColor)' "$dashboard_qml")" "1"
check "Accent icon-tone makes the brightness glyph accent-colored" \
  "$(grep -A3 'text: "\\udb80\\udcdf"' "$dashboard_qml" | grep -c 'color: root.accentDashboardHeaders ? root.accent : root.textColor')" "1"
check "Accent icon-tone makes player title and prev/next glyphs accent-colored" \
  "$(grep -c 'color: root.accentDashboardHeaders ? root.accent : root.textColor' "$dashboard_qml")" "4"
check "Accent icon-tone makes the player album row accent-muted" \
  "$(grep -c 'Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.72)' "$dashboard_qml")" "1"
check "Accent icon-tone makes player artist and duration rows accent-muted" \
  "$(grep -c 'Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.62)' "$dashboard_qml")" "2"
check "empty notification state shows a large centered icon above the label" \
  "$(grep -A14 'visible: notificationList.count === 0' "$dashboard_qml" | grep -c 'font.pixelSize: 42')" "1"
check "empty notification state uses the plain leaf glyph" \
  "$(grep -A10 'visible: notificationList.count === 0' "$dashboard_qml" | grep -c 'text: "\\udb80\\udf2a"')" "1"
check "empty notification icon follows Accent icon-tone" \
  "$(grep -A14 'visible: notificationList.count === 0' "$dashboard_qml" | grep -c 'color: root.accentDashboardHeaders ? root.accent : root.muted')" "1"

printf '\n%d passed, %d failed\n' "$pass" "$fail_count"
[[ "$fail_count" -eq 0 ]]
