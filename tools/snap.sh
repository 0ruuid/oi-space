#!/bin/zsh
# Isolated native window snapshots, with no changes to appearance preferences.
set -euo pipefail
app="$HOME/Applications/OiSpace.app/Contents/MacOS/OiSpace"
shots=$(mktemp -d /tmp/oi-space-shots.XXXXXX)
for page in empty no-tabs search editor document-table document-table-editing document-table-wide document-table-settings document-table-cell-menu node-icons node-icon tabs overflow-tabs editor-collapsed editor-caret editor-menu markdown-source markdown-preview board column-color detail property-date single-column empty-board overflow-board composer properties page-menu page-delete column-delete card-delete page-picker board-menu spaces space-create embeds embed-insert video-insert; do
  for mode in light dark; do
    APP_STORE="$shots/$page-fixture.json" APP_PAGE="$page" APP_APPEARANCE="$mode" APP_SNAPSHOT="$shots/$page-$mode.png" "$app" "$@"
    test -s "$shots/$page-$mode.png"
  done
done
print -r -- "$shots"
