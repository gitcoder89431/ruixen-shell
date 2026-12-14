#!/usr/bin/env bash
# Pure function, no side effects: computes the restored `.bar` object
# uninstall.sh writes back, preserving third-party/foreign bar-layout
# entries a user added or moved while Ruixen was installed instead of
# wholesale-discarding them along with Ruixen's own. Direct review
# finding ("Preserve third-party bar widgets added while Ruixen is
# installed during uninstall", #26): uninstall.sh used to just
# `.bar = $pristineBar`, a full replace -- any widget a user added
# after Ruixen took over the bar slot (their own plugin, or one moved
# there from elsewhere) vanished from the layout the instant they
# uninstalled, even though the plugin's own files were untouched.
#
# Reads three JSON values as arguments:
#   $1 pristine bar object -- install.sh's own shell.json.pre-ruixen
#      snapshot's .bar, the user's real bar exactly as it was the
#      first time Ruixen ever touched shell.json.
#   $2 current bar object -- the LIVE shell.json's .bar, read by
#      uninstall.sh before anything is restored. Whatever the user's
#      desktop actually looks like right now: Ruixen's own widgets,
#      plus any foreign additions/moves made while Ruixen was active.
#   $3 the canonical Ruixen-owned bar object -- lib/ruixen-bar-
#      canonical.json's own content, the SAME file
#      lib/build-shell-json.sh reads, so "what Ruixen owns" can never
#      drift between install and uninstall.
#
# If the pristine bar has no `.layout` key at all (a genuinely
# different bar implementation that never used this
# {left,center,right}-region convention, e.g. tests/uninstall-bar-
# restore.sh's own local.neon-bar fixture), it's returned completely
# unchanged -- injecting a `.layout` key a bar doesn't understand
# wouldn't make any preserved widget actually appear anywhere real
# anyway, and this matches the exact-restoration behavior that existing
# test already expects.
#
# Otherwise, this is a GLOBAL merge across all three regions together,
# not three independent per-region ones -- an early version of this
# script did exactly that and got it wrong two different ways, both
# caught by testing against #26's own fixture list before this was ever
# wired into uninstall.sh:
#   - A widget present in BOTH baseline and current but with DIFFERENT
#     inline settings (the user changed something while Ruixen was
#     active) kept the STALE baseline settings, because "already in
#     baseline" alone was enough to skip it -- current's own edited
#     copy never got a chance to win.
#   - A widget the user dragged to a DIFFERENT region while Ruixen was
#     active came out DUPLICATED: once in its old baseline region
#     (nothing there recognized it had moved), and again in its new
#     current region (a legitimate "foreign survivor" for THAT region,
#     computed independently).
# The fix: resolve each non-Ruixen-owned id to exactly ONE final
# (region, entry) pair -- current's copy if the id still exists
# anywhere in current (reflects the user's latest intent: unchanged,
# moved, or edited), else baseline's copy -- before ever grouping
# anything back into left/center/right arrays.
#
# "Ruixen-owned" is that GLOBAL id set (every id anywhere in the
# canonical layout, regardless of which region it's canonically in),
# not a per-region one, and NOT inferred from an "omarchy." vs
# "ruixen." id prefix -- Ruixen's own canonical layout deliberately
# places several stock omarchy.* entries too (the clock, the menu,
# ...), and those must be recognized as Ruixen-managed here exactly
# the same way, never mistaken for something the user added.
#
# id-less entries can't be correlated across baseline/current at all
# (nothing to match on), so both sides pass straight through in their
# own original region unconditionally -- conservative in the sense
# that destroying a user's real (if oddly-shaped) entry would be worse
# than one appearing exactly where it already was, even at the cost of
# a possible duplicate if the same id-less entry happens to exist on
# both sides.
#
# A region's own current/baseline entries are deduped to unique ids
# (keeping the first occurrence, original order) before use --
# defensive against a genuinely malformed/duplicated live layout, not
# something expected in practice; caught live while testing this exact
# function against a synthetic duplicate-id fixture, not assumed.
set -Eeuo pipefail

pristine_bar="$1"
current_bar="$2"
ruixen_canonical_bar="$3"

jq -n \
  --argjson pristineBar "$pristine_bar" \
  --argjson currentBar "$current_bar" \
  --argjson ruixenBar "$ruixen_canonical_bar" \
  '
  def uniqueInOrder:
    reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);

  # Issue #116: the real native shell.json contract (4.5+) has SIX
  # sections -- left, centerBegin, center, centerEnd, tray, right -- not
  # three. pristineBar is install.sh own untouched shell.json.pre-ruixen
  # snapshot, so it can genuinely have widgets sitting in any of the
  # three this used to skip; currentBar never does (Ruixen own layout
  # only ever uses left/center/right), so walking all six here is a
  # no-op for currentBar and the real fix for pristineBar.
  def flattenRegions:
    [ ("left","centerBegin","center","centerEnd","tray","right") as $r
      | (.layout[$r] // [])[] | {region: $r, entry: .} ];

  # The same placement mapping lib/build-shell-json.sh own toRuixenRegion
  # uses on install, needed here only to detect whether the user actively
  # MOVED a foreign widget to a different Ruixen region while Ruixen was
  # active (current region does not match baseline native region mapped
  # through this) -- not to recover the true native region itself, which
  # comes straight from pristineBar below instead.
  def toRuixenRegion:
    if . == "centerBegin" or . == "centerEnd" then "center"
    elif . == "tray" then "right"
    else . end;

  def taggedById:
    map(select(.entry.id != null)) | INDEX(.entry.id);

  if ($pristineBar.layout == null) then
    $pristineBar
  else
    ($ruixenBar | flattenRegions | map(select(.entry.id != null) | .entry.id)) as $ownedIds

    | ($pristineBar | flattenRegions) as $baselineFlat
    | ($currentBar | flattenRegions) as $currentFlat
    | ($baselineFlat | taggedById) as $baselineById
    | ($currentFlat | taggedById) as $currentById

    | ($baselineFlat | map(select(.entry.id != null) | .entry.id) | uniqueInOrder) as $baselineIdOrder
    | ($currentFlat | map(select(.entry.id != null) | .entry.id) | uniqueInOrder
        | map(select(($baselineById[.]) == null))) as $currentOnlyNewIds
    | ($baselineIdOrder + $currentOnlyNewIds) as $allIdsInOrder

    # Resolve each non-owned id to its FINAL {region, entry} -- current
    # wins if present, else baseline. `.id as $id |` is REQUIRED here,
    # not cosmetic: `$ownedIds | index(.id)` (no capture) re-binds `.`
    # to $ownedIds itself before `.id` evaluates, so `.id` tries to
    # index the ARRAY, not the id being tested -- caught live while
    # testing this exact function, not assumed: it fails with "Cannot
    # index array with string ("id")" every time without the capture.
    #
    # The REGION is resolved separately from the entry content, and
    # deliberately does not always just follow whichever side won the
    # content: baseline is the one place a true native centerBegin/
    # centerEnd/tray region is ever recorded (currentBar structurally
    # cannot hold one), so it wins the region UNLESS the user visibly
    # moved the widget to a different Ruixen region while active --
    # detected by comparing current region against baseline native
    # region mapped through the same install-side toRuixenRegion. A
    # widget never touched restores to its exact original native
    # section; one the user dragged elsewhere restores into that plain
    # left/center/right choice instead, honoring the deliberate move
    # at the cost of the finer-grained native distinction only in that
    # one case.
    | ([ $allIdsInOrder[] | . as $id
        | select(($ownedIds | index($id)) == null)
        | (if $currentById[$id] != null then $currentById[$id].entry else $baselineById[$id].entry end) as $finalEntry
        | ($baselineById[$id].region) as $baselineRegion
        | ($currentById[$id].region) as $currentRegion
        | (if $baselineRegion != null and $currentRegion != null then
             (if ($baselineRegion | toRuixenRegion) == $currentRegion then $baselineRegion else $currentRegion end)
           elif $baselineRegion != null then $baselineRegion
           else $currentRegion end) as $finalRegion
        | { region: $finalRegion, entry: $finalEntry }
      ]) as $resolvedNamedEntries

    | ($baselineFlat | map(select(.entry.id == null))) as $baselineIdless
    | ($currentFlat | map(select(.entry.id == null))) as $currentIdless

    | ($resolvedNamedEntries + $baselineIdless + $currentIdless) as $allResolved

    # Output every region pristineBar.layout originally had (so a
    # genuinely native centerBegin/centerEnd/tray section round-trips
    # as itself, not just whatever Ruixen happened to bucket it into),
    # plus left/center/right unconditionally -- every id this function
    # can ever place something into resolves to one of those five, or
    # one of pristineBar own original keys, so this set always covers
    # every resolved region with nothing left stranded outside it.
    | (($pristineBar.layout | keys) + ["left","center","right"] | unique) as $outputRegions
    | $pristineBar
      + { layout: (reduce $outputRegions[] as $region
            ({}; . + { ($region): [$allResolved[] | select(.region == $region) | .entry] })) }
  end
  '
