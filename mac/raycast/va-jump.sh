#!/bin/zsh

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Voice: Jump to Waiting Tab
# @raycast.mode silent

# Optional parameters:
# @raycast.icon 🎙️
# @raycast.packageName Voice Actions
# @raycast.description What an L tap on the controller does: go to the tab with the oldest waiting permission request, or else the oldest waiting summary, and play it.

# Raycast runs this outside Supacode, so the supacode command isn't on its PATH.
path+=(/Applications/supacode.app/Contents/Resources/bin)
exec ${0:A:h}/../bin/va-listen --jump "$@"   # "$@": --dry from a terminal prints the jump without making it
