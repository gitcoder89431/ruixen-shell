#!/usr/bin/env bash
# Static contract for the Ruixen Launcher clipboard extension. It should
# reuse Omarchy's native clipboard history and paste helpers rather than
# introducing a second clipboard backend.
set -Eeuo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd -- "$script_dir/.." && pwd)"
launcher_qml="$repo_dir/ruixen.launcher/Launcher.qml"
content_qml="$repo_dir/ruixen.launcher/extensions/clipboard/ClipboardContent.qml"
details_qml="$repo_dir/ruixen.launcher/extensions/clipboard/ClipboardDetailsPanel.qml"
model_js="$repo_dir/ruixen.launcher/extensions/clipboard/ClipboardHistory.js"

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

check "Launcher imports the clipboard extension folder" \
  "$(grep -c 'import "extensions/clipboard"' "$launcher_qml")" "1"
# Issue #104: row id/providerId/label and the activation dispatch all
# moved out of Launcher.qml into ExtensionRegistry.js / its one generic
# extMatch block -- see that file's own header and
# launcher-settings-search-clear.sh's for the before/after.
registry_js="$repo_dir/ruixen.launcher/extensions/ExtensionRegistry.js"
check "ExtensionRegistry has a Clipboard History landing row" \
  "$(grep -c 'label: "Clipboard History"' "$registry_js")" "1"
check "Launcher activates clipboard-extension in-process, through the generic registry lookup" \
  "$(grep -c 'ExtensionRegistry.byProviderId(result.providerId)' "$launcher_qml")" "1"
check "Launcher records clipboard frecency, through the generic registry lookup" \
  "$(grep -c 'omarchyActionId: "ruixen.clipboard"' "$registry_js")" "1"
check "Launcher instantiates ClipboardContent" \
  "$(grep -c 'ClipboardContent {' "$launcher_qml")" "1"

check "ClipboardContent reads Omarchy native clipboard history" \
  "$(grep -c '/.local/state/omarchy/clipboard-history.json' "$content_qml")" "1"
check "ClipboardContent uses native text paste helper by history index" \
  "$(grep -c 'omarchy-clipboard-paste-text.*--history-index' "$content_qml")" "2"
check "ClipboardContent uses native image paste helper" \
  "$(grep -c 'omarchy-clipboard-paste-file' "$content_qml")" "2"
check "ClipboardContent default row activation copies instead of pasting" \
  "$(( $(grep -A8 'function activateSelection' "$content_qml" | grep -c 'root.copySelected()') + $(grep -c 'onRowActivated: (idx) => { root.selectedIndex = idx; root.copySelected() }' "$content_qml") ))" "2"
check "ClipboardContent does not use cliphist" \
  "$(grep -Rhi 'cliphist' "$repo_dir/ruixen.launcher/extensions/clipboard" | wc -l)" "0"
check "ClipboardContent uses compact icon+name rows, with no subtitle/kind columns" \
  "$(grep -c 'filesMode: true' "$content_qml")" "1"
check "Clipboard model classifies URL-shaped text as Link with a link icon" \
  "$(( $(grep -c 'looksLikeLink' "$model_js") + $(grep -c '"\\uf0c1"' "$model_js") + $(grep -c 'kind: "Link"' "$model_js") ))" "7"
check "Clipboard model labels image rows by dimensions instead of filename" \
  "$(( $(grep -c 'var prefix = entry.qr ? "QR Image" : "Image"' "$model_js") + $(grep -c 'prefix + " (" + dims + ")"' "$model_js") ))" "2"
check "ClipboardDetailsPanel exposes an image path action (copy, not paste -- no reason to auto-type a path into whatever's focused)" \
  "$(grep -c 'onCopyPathRequested' "$content_qml")$(grep -c 'label: "Copy Path"' "$details_qml")" "11"
check "ClipboardDetailsPanel omits temporary/internal path metadata rows" \
  "$(grep -c 'value: root.entry.path' "$details_qml")" "0"
check "ClipboardContent fetches image dimensions through the shared file parser" \
  "$(grep -c 'FileSearchRanking.parseFileDimensions' "$content_qml")" "1"
check "ClipboardContent fetches image byte size with stat" \
  "$(grep -Fc '["stat", "--format=%s|%n"' "$content_qml")" "1"
check "ClipboardContent decodes image QR payloads into a Ruixen sidecar cache" \
  "$(( $(grep -c 'clipboard-qr-cache.json' "$content_qml") + $(grep -c 'zbarimg' "$content_qml") + $(grep -c 'requestQrPayloads' "$content_qml") + $(grep -c 'mergeQr' "$content_qml") ))" "7"
check "ClipboardDetailsPanel shows image dimensions and size metadata" \
  "$(( $(grep -c 'label: "Dimensions"' "$details_qml") + $(grep -c 'label: "Size"' "$details_qml") ))" "2"
check "ClipboardDetailsPanel shows decoded QR payload metadata for images" \
  "$(grep -c 'label: "QR"' "$details_qml")" "1"
check "ClipboardDetailsPanel shows text character and word counts" \
  "$(( $(grep -c 'function characterCount' "$details_qml") + $(grep -c 'function wordCount' "$details_qml") + $(grep -c 'label: "Characters"' "$details_qml") + $(grep -c 'label: "Words"' "$details_qml") ))" "4"
check "ClipboardDetailsPanel keeps character and word counts text-only, not links" \
  "$(grep -c 'root.entry.type === "text" && !root.entry.secret' "$details_qml")" "1"
check "ClipboardDetailsPanel previews links through the same text preview surface" \
  "$(grep -c 'visible: root.isTextual' "$details_qml")" "1"
check "Clipboard model preserves source history indexes" \
  "$(grep -c 'sourceIndex: index' "$model_js")" "2"

check "ClipboardContent probes image labels through a bounded, cached, single worker" \
  "$(( $(grep -c 'imageProbeLimit' "$content_qml") + $(grep -c 'imageLabelsDirty' "$content_qml") + $(grep -c 'mergeDimensions' "$content_qml") ))" "7"
check "ClipboardContent keeps the selection by identity across history reloads and pin/unpin" \
  "$(grep -c 'ClipboardHistory.entryKey' "$content_qml")" "8"
check "ClipboardDetailsPanel caps the text preview" \
  "$(grep -c 'ClipboardHistory.previewText' "$details_qml")" "1"

launcher_header="$repo_dir/ruixen.launcher/SearchHeader.qml"
check "Actions are collapsed into one metadata row with compact buttons" \
  "$(grep -c 'text: "Actions"' "$details_qml")$(grep -c 'ClipboardMetaActionButton {' "$details_qml")" "17"
check "Action controls do not render keyboard helper text in the details panel" \
  "$(( $(grep -c 'hint:' "$details_qml") + $(grep -c 'Alt+' "$details_qml") + $(grep -c 'ClipboardActionRow' "$details_qml") ))" "0"
check "ClipboardContent reuses the Search Files action menu for Tab and right-click row actions" \
  "$(( $(grep -c 'ResultActionsMenu {' "$content_qml") + $(grep -c 'function focusRightPanel' "$content_qml") + $(grep -c 'onRowActionsRequested' "$content_qml") + $(grep -c 'function runClipboardAction' "$content_qml") ))" "4"
check "Clipboard action menu uses Launcher's theme-aware glass colors" \
  "$(( $(grep -A20 'ClipboardContent {' "$launcher_qml" | grep -c 'glassTint: root.glassTint') + $(grep -A20 'ClipboardContent {' "$launcher_qml" | grep -c 'glassBorder: root.glassBorder') + $(grep -c 'property color glassTint' "$content_qml") + $(grep -c 'property color glassBorder' "$content_qml") + $(grep -c 'glassTint: root.glassTint' "$content_qml") + $(grep -c 'glassBorder: root.glassBorder' "$content_qml") ))" "6"
# Pre-existing bug caught while touching this area: the old pattern
# ('glassTint: root.glassTint\\|glassBorder: root.glassBorder', single-
# quoted so the \\ is two literal backslashes) never matched either real
# line in basic grep regex -- this check always passed regardless of
# what Launcher.qml actually did. Fixed to real alternation (-E), and
# ThemeBrowserContent dropped from the "doesn't get these" list: it has
# its own ResultActionsMenu now (Tab support for Install/Pin/Uninstall,
# direct follow-up), so it legitimately needs them the same as
# Clipboard/Cliamp -- only Wallpapers' grid still has no actions menu
# of its own to need them for.
check "Launcher does not pass actions-menu-only glass props to extensions with no actions menu (Wallpapers' grid)" \
  "$(grep -A30 'WallpapersContent {' "$launcher_qml" | grep -cE 'glassTint: root.glassTint|glassBorder: root.glassBorder')" "0"
check "Launcher passes glass props to ThemeBrowserContent now that it has its own actions menu" \
  "$(grep -A30 'ThemeBrowserContent {' "$launcher_qml" | grep -cE 'glassTint: root.glassTint|glassBorder: root.glassBorder')" "2"
check "Launcher result action menu starts at the row column but keeps compact row-highlight width" \
  "$(( $(grep -c 'root.actionsMenuX = Math.max(8, Math.min(localPos.x,' "$launcher_qml") + $(grep -c 'menuWidth: resultsList.width - 12' "$launcher_qml") + $(grep -c 'localPos.x + 6' "$launcher_qml") + $(grep -c 'menuWidth: resultsList.width$' "$launcher_qml") ))" "2"
check "Clipboard action menu supports paste/copy/open/path/reveal/delete actions" \
  "$(( $(grep -c 'id: "paste"' "$content_qml") + $(grep -c 'id: "copy"' "$content_qml") + $(grep -c 'id: "open"' "$content_qml") + $(grep -c 'id: "path"' "$content_qml") + $(grep -c 'id: "reveal"' "$content_qml") + $(grep -c 'id: "delete"' "$content_qml") ))" "6"
check "ClipboardContent maps Alt+C/O/P/D through handleShortcut" \
  "$(grep -c 'function handleShortcut' "$content_qml")$(grep -c 'Qt.Key_[COPD])' "$content_qml")" "13"
check "SearchHeader only consumes Alt shortcuts when an extension opts in" \
  "$(grep -c 'interceptShortcuts && (event.modifiers & Qt.AltModifier)' "$launcher_header")" "1"
check "Launcher forwards shortcuts to the active extension's handleShortcut" \
  "$(grep -c 'handleShortcut' "$launcher_qml")" "4"
check "Delete is two-step" \
  "$(grep -c 'deleteArmedKey' "$content_qml")" "6"
# Issue #116: delete no longer rewrites the shared native
# clipboard-history.json (Omarchy's own clipboard service neither
# watches it for external edits nor exposes a deletion IPC target) --
# it hides the entry from this view instead, via the same entryKey()
# identity pinning already uses.
check "Delete no longer rewrites the shared clipboard-history.json (the old python atomic-replace is gone)" \
  "$(grep -c 'os.replace(tmp, history)' "$content_qml" || true)" "0"
check "Delete hides the entry via ClipboardHistory's own hideEntry(), identity-matched" \
  "$(grep -c 'ClipboardHistory\.hideEntry' "$content_qml")" "1"
check "Hidden entries live in their own Ruixen-owned state file, same convention as pinning" \
  "$(grep -c 'clipboard-hidden.json' "$content_qml")" "1"

check "Empty state distinguishes no-matches from empty history" \
  "$(grep -c 'No matching clipboard entries' "$details_qml")" "1"
check "Clipboard shortcuts are documented" \
  "$(grep -c 'Alt+D' "$repo_dir/docs/LAUNCHER.md")$(grep -c 'Alt+D' "$repo_dir/docs/KEYBINDS.md")" "11"

check "Clipboard model classifies colors, paths, JSON, emails and secrets" \
  "$(grep -c 'subtype: "color"\|subtype: "path"\|subtype: "json"\|subtype: "email"\|subtype: "secret"' "$model_js")" "5"
check "Secrets are masked by default and revealed per entry (Alt+R)" \
  "$(grep -c 'root.masked' "$details_qml")$(grep -c 'Qt.Key_R' "$content_qml")" "11"
check "Path and email entries open through xdg-open" \
  "$(grep -c 'xdg-open' "$content_qml")" "2"

check "ClipboardContent has a Type filter chip and Recent/By Type sort chips" \
  "$(grep -c 'function cycleKindFilter' "$content_qml")$(grep -c 'function toggleSort' "$content_qml")$(grep -c 'id: chipRow' "$content_qml")" "111"
check "Clipboard model filters and sorts through one view object" \
  "$(grep -c 'function visibleEntries\|function kindsPresent' "$model_js")" "2"

check "ClipboardContent guards mouse hover against keyboard-nav scroll snapback -- same fix already ported into Launcher.qml/ThemeBrowserContent.qml/CliampContent.qml for the identical bug" \
  "$(( $(grep -c 'property bool hoverArmed: false' "$content_qml") + $(grep -c 'property point hoverArmBaseline: Qt.point(-1, -1)' "$content_qml") + $(grep -c 'if (root.hoverArmed && !root.rightFocused) root.selectedIndex = idx' "$content_qml") + $(grep -c 'HoverHandler {' "$content_qml") ))" "4"
check "hoverArmed resets on every selectedIndex change AND on (re)open" \
  "$(( $(grep -c 'root.hoverArmed = false' "$content_qml") + $(grep -c 'root.hoverArmBaseline = Qt.point(-1, -1)' "$content_qml") ))" "4"

check "Pinned entries live in a Ruixen-owned state file, independent of Omarchy's own capped history" \
  "$(grep -c 'clipboard-pinned.json' "$content_qml")" "1"
check "Pin/unpin is wired through the action menu, Alt+I, and the details panel" \
  "$(( $(grep -c 'id: "pin"' "$content_qml") + $(grep -c 'Qt.Key_I' "$content_qml") + $(grep -c 'onPinRequested' "$content_qml") + $(grep -c 'signal pinRequested' "$details_qml") ))" "4"
check "Pin layer reuses the same mkdir-p + atomicWrites FileView convention as Cliamp's own favorites" \
  "$(( $(grep -c 'id: pinnedFile' "$content_qml") + $(grep -c 'id: ensurePinnedDirProc' "$content_qml") ))" "2"
check "Hidden-entry layer (issue #116) reuses the exact same atomicWrites FileView convention" \
  "$(( $(grep -c 'id: hiddenFile' "$content_qml") + $(grep -A6 'id: hiddenFile' "$content_qml" | grep -c 'atomicWrites: true') ))" "2"
check "atomicWrites is set on exactly the two Ruixen-owned state files (pinned + hidden), not the shared native history" \
  "$(grep -c 'atomicWrites: true' "$content_qml")" "2"
check "rows() is handed the resolved pinned list so the Pinned section renders, and image/QR probing covers it too" \
  "$(grep -c 'root.pinnedEntries)' "$content_qml")" "3"
check "A purged pin still pastes/copies/deletes by identity, not a stale history index" \
  "$(( $(grep -c 'sourceIndex < 0' "$content_qml") + $(grep -c 'sourceIndex >= 0' "$content_qml") ))" "4"
check "Pin shortcut is documented" \
  "$(grep -c 'Alt+I' "$repo_dir/docs/LAUNCHER.md")$(grep -c 'Alt+I' "$repo_dir/docs/KEYBINDS.md")" "11"

check "run-all includes launcher clipboard extension contract" \
  "$(grep -c 'launcher-clipboard-extension\.sh' "$script_dir/run-all.sh")" "1"

printf '\n%d passed, %d failed\n' "$pass" "$fail_count"
[[ "$fail_count" -eq 0 ]]
