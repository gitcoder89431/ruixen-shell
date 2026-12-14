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

printf '\n%d passed, %d failed\n' "$pass" "$fail_count"
[[ "$fail_count" -eq 0 ]]
