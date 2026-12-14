#!/usr/bin/env bash
# Issue #116: static regression guards for the Omarchy 4.5/4.6
# compatibility fixes -- a plain offline source check, same style as
# every other test in this directory, not a live-runtime claim (the
# dev machine was still on 4.0.6 when these fixes landed; see
# COMPATIBILITY.md).
set -Eeuo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd -- "$script_dir/.." && pwd)"
barpanel_qml="$repo_dir/bars/v2/ruixen.bar/BarPanel.qml"
workspaces_qml="$repo_dir/bars/widgets/ruixen.workspaces/Workspaces.qml"
build_shell_json="$repo_dir/lib/build-shell-json.sh"
merge_uninstall_bar="$repo_dir/lib/merge-uninstall-bar.sh"
notification_service_qml="$repo_dir/bars/widgets/ruixen.notch/NotificationService.qml"
notification_model_js="$repo_dir/bars/widgets/ruixen.notch/NotificationModel.js"
clipboard_content_qml="$repo_dir/ruixen.launcher/extensions/clipboard/ClipboardContent.qml"
clipboard_history_js="$repo_dir/ruixen.launcher/extensions/clipboard/ClipboardHistory.js"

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

# Omarchy 4.6 removed qs.Ui.ScreenMoveRemap (Hyprland 0.57 fixed the
# underlying monitor-move bug natively, confirmed via the merged
# omacom/omarchy PR #17229) -- keeping the import/usage would be a hard
# QML failure, not a quiet behavior change.
check "BarPanel.qml no longer instantiates ScreenMoveRemap (mentioning it in a comment is fine)" \
  "$(grep -c "ScreenMoveRemap {" "$barpanel_qml" || true)" "0"

check "BarPanel.qml no longer references the removed remapGuard" \
  "$(grep -c "remapGuard" "$barpanel_qml" || true)" "0"

# Omarchy 4.5+ gives each monitor its own block of 10 workspace IDs,
# tracked in ~/.local/state/omarchy/monitors/workspaces -- the widget
# needs to resolve its own monitor/block rather than assume one flat
# global 1-10 list (confirmed against the tagged omacom/omarchy v4.6.1
# shell/plugins/bar/widgets/Workspaces.qml).
check "ruixen.workspaces resolves its own monitor via Hyprland.monitorFor" \
  "$(grep -c "Hyprland.monitorFor" "$workspaces_qml" || true)" "1"

check "ruixen.workspaces reads the per-monitor workspace-block state file" \
  "$(grep -c '/omarchy/monitors/workspaces' "$workspaces_qml" || true)" "1"

check "ruixen.workspaces no longer caps workspace ids at a flat id<=10 filter" \
  "$(grep -c 'id > 0 && id <= 10' "$workspaces_qml" || true)" "0"

check "ruixen.workspaces no longer reads the global Hyprland.focusedWorkspace singleton" \
  "$(grep -c "Hyprland\.focusedWorkspace" "$workspaces_qml" || true)" "0"

check "ruixen.workspaces dispatches through Hyprland.dispatch directly, not a hyprctl shellout" \
  "$(grep -c 'Hyprland\.dispatch(".*")' "$workspaces_qml" || true)" "2"

# Omarchy 4.5+ shell.json has six bar.layout sections (left,
# centerBegin, center, centerEnd, tray, right), not three -- the
# install/uninstall foreign-widget carry-over logic used to only walk
# three, silently dropping anything a native bar had placed in the
# other three on takeover. tests/shell-json-merge.sh and
# tests/merge-uninstall-bar.sh cover the live behavior; these are just
# the static "did the six-region walk actually land in the source"
# guards.
check "build-shell-json.sh flattenRegions walks all six real bar sections" \
  "$(grep -c '"left","centerBegin","center","centerEnd","tray","right"' "$build_shell_json" || true)" "1"

check "build-shell-json.sh maps centerBegin/centerEnd/tray onto a Ruixen region on carry-over" \
  "$(grep -c "def toRuixenRegion" "$build_shell_json" || true)" "1"

check "merge-uninstall-bar.sh flattenRegions walks all six real bar sections" \
  "$(grep -c '"left","centerBegin","center","centerEnd","tray","right"' "$merge_uninstall_bar" || true)" "1"

check "merge-uninstall-bar.sh restores a widget to its true original native region, not just currentBar region" \
  "$(grep -c "baselineRegion" "$merge_uninstall_bar" || true)" "4"

# Omarchy 4.5+'s real notification service persists live.json/
# history.json (each one JSON array) instead of a per-notification file
# across a live-popup directory plus a history/ subdirectory (confirmed
# against the real 4.6.1 install's own Store.js).
check "NotificationService.qml reads live.json/history.json, not the old history/ subdirectory" \
  "$(grep -c "historyDir" "$notification_service_qml" || true)" "0"

check "NotificationService.qml watches both files directly instead of sweeping on a timer" \
  "$(grep -c "id: liveFileView\|id: historyFileView" "$notification_service_qml" || true)" "2"

check "NotificationModel.js uses the row's own native key, not a synthesized timestamp-originalId one" \
  "$(grep -c "function rowKey" "$notification_model_js" || true)" "0"

# Omarchy 4.6.1's own clipboard service (confirmed against the real
# install's Clipboard.qml) neither watches clipboard-history.json for
# external edits nor exposes a deletion IPC target -- rewriting that
# shared file directly on delete (the old mechanism) could silently
# lose the edit to the native service's own next write.
check "ClipboardContent.qml no longer rewrites the shared clipboard-history.json on delete" \
  "$(grep -c "os.replace(tmp, history)" "$clipboard_content_qml" || true)" "0"

check "ClipboardHistory.js hides a deleted entry via its own state instead" \
  "$(grep -c "function hideEntry" "$clipboard_history_js" || true)" "1"

printf '\n%d passed, %d failed\n' "$pass" "$fail_count"
[[ "$fail_count" -eq 0 ]]
