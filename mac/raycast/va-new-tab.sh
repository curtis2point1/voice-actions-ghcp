#!/bin/zsh

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Voice: New Claude Tab
# @raycast.mode silent

# Optional parameters:
# @raycast.icon 🎙️
# @raycast.packageName Voice Actions
# @raycast.description What Y on the controller opens, without the take: a new Supacode tab, in front, running this Mac's coordinator (coo) as a voice tab.

# Raycast runs this outside Supacode, so the supacode command isn't on its PATH.
path+=(/Applications/supacode.app/Contents/Resources/bin)
${0:A:h}/../bin/va-new >/dev/null || exit   # its output is the new tab's IDs, which Raycast would show
supacode open   # bring Supacode forward from another app: the tab is there to type into
