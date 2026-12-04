# va-check-hooks.jq: how ~/.claude/settings.json's voice hooks differ from mac/hooks/settings.json's,
# for va-check: jq -r -f va-check-hooks.jq --arg hooks <checkout's mac/hooks/> --slurpfile want
# mac/hooks/settings.json ~/.claude/settings.json. A voice hook is one whose command is in <hooks>; each
# is its event, matcher, type, command (the template's with <hooks>' path), timeout and async. Prints
# "<event> <script>" for each one the template has and settings.json lacks or has differently, and for
# each one settings.json has that the template doesn't (a stale copy). Other hooks are left alone.
def flat: [.hooks // {} | to_entries[] | .key as $event | .value[]? | (.matcher // "") as $matcher
  | .hooks[]? | {$event, $matcher, type, command, timeout, async: (.async // false)}];
def script: .command | split("/") | last;
($want[0] | flat | map(.command = $hooks + script)) as $template
| (flat | map(select(.command | type == "string" and startswith($hooks)))) as $installed
| ($template - $installed) + ($installed - $template) | map("\(.event) \(script)") | unique | .[]
