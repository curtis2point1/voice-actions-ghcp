#!/bin/zsh -f
# visual.sh: the visual summary window (specs/archive/mac-visual-summary.md, specs/archive/mac-status-panel.md).
# bin/va-visual: nothing without the server's port file or with nothing answering on it; a reply's
# file with its markdown, title and start; NONE as empty, a failed call as failed, a call past the
# limit as timeout; an older turn's never replacing a newer one's; the reply file, exactly as piped,
# before the call. The server (visual/server.py, through bin/va-visual-server): the stream's first
# event is the tab in front's file, each view with its session, a new tab's or a rewritten file's
# comes within 1 s, a tab with no file sends its session alone, no answer from Supacode keeps the last, ?session= follows its session
# whatever is in front, another Host gets 403, and stop (SIGTERM) removes the port file. The status
# (visual/fixtures/: a saved agents list and QUEUE.md, with zmx list naming the fixture's own pids):
# /status's sessions, tabs and queue; its sidebar (visual/fixtures/'s saved supacode list outputs), one
# list with each row's repo, in Supacode's order with no run/recent-tabs.json or an unreadable one, in
# that file's order first with one (an ID with no row skipped), Claude Code tabs only, a fresh run/tab-activity.json's counts and none
# from one 11 s old; a tab's context from a made-up transcript (VA_CLAUDE_PROJECTS, the test's own),
# again when it grows, with its message text's marker in neither the status nor the log; the agent
# and context marks, from config.sh and then config.local.sh at a restart; voice_on and summary_waiting each way; a change to the agents
# list or the queue file as a status event within 5 s; POST /page round the four pages each way and
# by name, each as a page event within 1 s, 400 for anything else, 403 for another Host; POST
# /scroll (AO-12): on the reply page left and right as scroll events, answered top or end with no
# event at the edge POST /reply-edge reports (a short reply at both), up and down still the page
# switch there, "no" on every other page, with no window open, with no edge reported yet and for a
# tab with no row (norow); and with node, a live reply page
# in headless Chrome scrolled five lines a press, gliding, quick presses adding up, an edge answered
# and no page change at either end (fixtures/reply-scroll.mjs, over the DevTools protocol). The phone
# and the row tap (specs/mac-visual-mobile.md): the phone's own listener (VA_VISUAL_TAILNET_LISTEN=0,
# its port from its start line; decision 12) with the tailnet name and a made-up owner login from a
# stub tailscale, logged with only that a login was found and the login never logged; there, only the
# tailnet Host with VA_VISUAL_TAILNET_PORT's port and the owner's Tailscale-User-Login (403 with none or
# another user's, the stream and POST /focus too; decision 11), a local Host refused with or without
# the login, and every POST needing the tailnet page's Origin; the desk's listener refusing the tailnet
# Host; the frame guard on both; the web app manifest and its two icons (step 9) with their types and
# the page's guards on both listeners, and with node Chrome's own install checks on a live page
# (fixtures/app-manifest.mjs); POST /focus handing {"tab":"<id>"} and its
# newline to a stand-in listener on run/focus.sock for the desk's and the phone's Host and Origin, a
# UUID included, 503 with no listener, 403 for no Origin, another site's, http on the tailnet or
# another Host, 400 for a bad ID or 65 bytes, and nothing refused reaching it; each sidebar row's
# data-tab, and with node a live row clicked (fixtures/row-click.mjs) arriving as its line; and the
# phone layout at 412x915, a mobile device metrics override (fixtures/phone-view.mjs; decisions 13 to
# 15): four full-width views in a
# scroll-snap row, the sidebar first, then summary, spoken and reply, two touch swipes to the summary
# and the spoken view, the window's page
# file unchanged, a POST /page moving the desk's page and not the view, the D-pad's steps (stepView)
# right, wrapping, and left, a wide diagram scrolling in its own box at the CSS size, a wide table
# reachable sideways, the view reported hidden in the background and again once back, and hidden when
# turned to landscape (out of the layout), a view again upright, and a reply's wide table in its own
# sideways box, the reply not scrolling sideways, a swipe on its text moving back to the spoken view,
# and the spoken text as large as fits the screen; Mac mode's highlight (a playing.json with no audio
# here) estimated on both listeners and, with node, moving in the phone layout
# (fixtures/phone-highlight.mjs), and none out of Mac mode. The page
# (visual/index.html): headless Chrome's --dump-dom of fixtures, pinned with ?session= and &once=1,
# when both vendored files are in visual/vendor/ (otherwise one line says it was skipped): the summary
# as before; the status page's compact and detailed views (sessions in order, their marks, the done
# worker, the queue's rows, a closed section's 10 newest, No queue file., Can't list sessions.); the
# reply page at its top, unscrolled, with a script shown as text and mermaid left as code; the spoken
# page's Last spoken and Not heard yet, a tag shown as text, the tab's name and status (Working, Idle,
# Waiting for …, none without a session), and a long summary's type made smaller to fit; the word
# highlight (VA-50, VA-93) from a run/playing.json as va-speak's stream writes it: an estimated length
# while the .part downloads, the last word held past it, a complete file's length at once, a word
# marked mid-way with those before it dimmed, a summary queued mid-playback kept off the page (the
# playing one stays, its file removed included) until playing.json goes, plain text past the end,
# and a fresh stream marked before its length is known, then going on from where it
# was once its real length comes 2 s in. The tab sidebar, at 1920x1080: shown on the spoken, summary and
# reply pages with the main area at least 75% of the width, and not on the status page, which is full
# width; its rows in one list, no headings, in Supacode's order, then in run/recent-tabs.json's, each
# with its repo, name, state, count above zero and context, marked past the first mark and strongly past the second, and a dot
# before the name of each row with a waiting summary, the highlighted one included (VA_VISUAL_SHOT=<file.png> saves light and
# dark screenshots of it); it fits without
# scrolling; the view's tab highlighted, moving with the tab in front; a tab with no row showing only
# "Not a Claude Code tab". Copilot mode (VA_AGENT=copilot in the copy's config.local.sh, a server
# restart with ps stubbed for it alone): the agent and marks from config.local.sh; made-up sessions
# under the test's VA_COPILOT_STATE, the status page and the sidebar listing the one in its tab, none
# for a live lock with no tab or a stale status file (which Claude Code mode never reads); the row's
# context against its window, marked past 80%; no marker from its event log or workspace.yaml in the
# status or the log; and "Not a Copilot tab" for a Claude Code tab.
# The Stop hook (hooks/stop.sh, with hooks/new/, if there is one, laid over hooks/ as the other hook
# tests do): a voice tab's Claude Code turn leaves its visual file and a Visual line with the hook's
# start while the server runs, and neither without it; a notice's turn makes no visual call; a visual
# call that takes 10 s leaves the hook's exit and its output where they are without one. A Copilot
# turn (agentStop, VA_AGENT=copilot) writes its reply and visual files through a stub copilot -p with
# prompts/visual.md and the reply in one prompt, titled by its workspace.yaml, and a visual call that
# takes 10 s comes after the agentStop line and the spoken summary.
# It runs a copy of mac/ in a temporary folder with its own run/ and VA_VISUAL_PORT=0 (any free port,
# read from the copy's run/visual/server.port), never the live mac/run/ or port 8788, with stubs first
# on PATH for claude and copilot (no real call; `claude agents --json` prints the test's agents
# file), supacode (its tab in front is a file the test changes, and its repo, worktree and tab lists
# the fixture's; it answers nothing else, so no tab is ever focused), zmx (`zmx list` prints the test's file) and the players (afplay, ffplay, say), the copy's va-speak, va-start and va-tts-server stubs that write down what they were asked,
# and ZDOTDIR an empty folder, so no zsh reads ~/.zshenv, which would put Homebrew first on PATH.
# Nothing plays and no model is called. Headless Chrome runs with a new temporary profile, apart from
# the Chrome in use. ps isn't stubbed: the fixture's 6-digit pids are in no live process table. About
# 70 s. Prints each check; exits 1 if any failed.
#   zsh -f mac/test/visual.sh
emulate zsh
setopt extendedglob
zmodload zsh/datetime

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-visual.XXXXXX) || exit 1
T=${T:A}
M=$T/repo/mac R=$T/repo/mac/run
trap '/bin/zsh -f $M/bin/va-visual-server stop >/dev/null 2>&1; pkill -f "$T/" 2>/dev/null; rm -rf $T' EXIT
CWD=$T/voice-actions   # the hook's session folder
mkdir -p $T/stubs $T/zdot $M $CWD $T/claude-sessions
cp -R $mac/config.sh $mac/vocabulary.txt $mac/bin $mac/prompts $mac/hooks $mac/visual $M/
cp -R $mac:h/shared $M:h/   # the spoken-reply guidance stop.sh reads (config.sh, VA_SPEECH)
[[ -d $mac/hooks/new ]] && cp $mac/hooks/new/*(.N) $M/hooks/
rm -rf $M/hooks/new $M/visual/__pycache__

stub() { print -r -- "#!/bin/zsh -f"$'\n'"$2" > $1; chmod +x $1 }
# claude: a call whose system prompt is prompts/visual.md is the visual call: its VA_SUMMARY, its
# arguments (the system prompt's apart) and its input go to visual.*; then by claude.mode it prints
# claude.out, fails, sleeps past the limit, or prints claude.out after 10 s (slow). Any other call
# (the Stop hook's spoken summary) has its input in summary.in and says "Fixed summary." at once.
stub $T/stubs/claude 'if [[ "$*" == "agents --json" ]]; then cat '$T'/agents.json; exit 0; fi
args=() prev= system=
for a in "$@"; do
  if [[ $prev == --system-prompt ]]; then system=$a; else args+=("${(q+)a}"); fi
  prev=$a
done
if [[ $system != "$(<'$M'/prompts/visual.md)" ]]; then cat > '$T'/summary.in; print "Fixed summary."; exit 0; fi
print -r -- "${VA_SUMMARY-}" > '$T'/visual.env
print -r -- "${args[*]}" > '$T'/visual.args
cat > '$T'/visual.in
case "$(<'$T'/claude.mode)" in
  fail) print -u2 "made-up failure"; exit 1 ;;
  sleep) exec sleep 5 ;;
  slow) sleep 10; cat '$T'/claude.out ;;
  *) cat '$T'/claude.out ;;
esac'
# copilot: a call whose prompt starts with prompts/visual.md is the visual call: its prompt goes to
# copilot-visual.in, its other arguments to copilot-visual.args, and it answers by claude.mode as the
# claude stub does (slow: after 10 s). Any other call (the summary) is written down in copilot.ran and
# says "Fixed summary." at once.
stub $T/stubs/copilot 'if [[ ${2-} == "$(<'$M'/prompts/visual.md)"* ]]; then
  print -r -- "$2" > '$T'/copilot-visual.in
  print -r -- "${(q+)@[3,-1]}" > '$T'/copilot-visual.args
  print -r -- "${VA_SUMMARY-}" > '$T'/copilot-visual.env
  case "$(<'$T'/claude.mode)" in
    slow) sleep 10; cat '$T'/claude.out ;;
    *) cat '$T'/claude.out ;;
  esac
  exit 0
fi
cat > /dev/null; print -r -- ran >> '$T'/copilot.ran; print "Fixed summary."'
# supacode: `tab list -f` prints the tab ID in the file front, and fails without it, as Supacode not
# answering; the sidebar's three list commands print the files in sc/ (repos, worktrees, and
# tabs/<worktree ID>), and fail without them; anything else is written down and fails.
stub $T/stubs/supacode 'if [[ "$*" == "tab list -f" ]]; then [[ -r '$T'/front ]] || exit 1; cat '$T'/front; exit 0; fi
case "$*" in
  "repo list") f='$T'/sc/repos ;;
  "worktree list --not-archived") f='$T'/sc/worktrees ;;
  "tab list -w "*) [[ $# == 4 && $4 != */* ]] && f='$T'/sc/tabs/$4 ;;
esac
if [[ -n $f ]]; then [[ -r $f ]] || exit 1; cat $f; exit 0; fi
print -r -- "$*" >> '$T'/supacode.other; exit 1'
for w in afplay ffplay say; do stub $T/stubs/$w 'print -r -- "'$w' $*" >> '$T'/played; exit 0'; done
# zmx: `list` prints the file zmx.list (the status page's tabs) and writes nothing down; anything else
# is written down as the players are.
stub $T/stubs/zmx 'if [[ "$*" == list ]]; then cat '$T'/zmx.list; exit 0; fi
print -r -- "zmx $*" >> '$T'/played; exit 0'
# tailscale: `status --json` names this Mac mac.example.ts.net on the tailnet (specs/mac-visual-mobile.md);
# anything else fails, so the test never changes a serve entry.
# Its owner is a made-up login (decision 11), never a real one.
print -r -- '{"Self":{"DNSName":"mac.example.ts.net.","UserID":42},"User":{"42":{"ID":42,"LoginName":"owner@example.com"}}}' \
  > $T/tailscale-status.json
stub $T/stubs/tailscale 'if [[ "$*" == "status --json" ]]; then cat '$T'/tailscale-status.json; exit 0; fi; exit 1'
stub $M/bin/va-speak 'print -r -- "$1|$2" >> '$T'/spoken.txt; print "test - - -"'
stub $M/bin/va-start ': >> '$T'/va-start.ran'
stub $M/bin/va-tts-server 'print stopped'

export ZDOTDIR=$T/zdot PATH=$T/stubs:$PATH VA_VISUAL_PORT=0 VA_VISUAL_TAILNET_LISTEN=0 VA_VOICE_SUMMARY=say VA_VOICE_SHORT=say \
  VA_SUGGESTION_WAIT_S=0 VA_CLAUDE_SESSIONS=$T/claude-sessions VA_IS_COORDINATOR=0 VA_IS_TALK=0 \
  VA_CLAUDE_PROJECTS=$T/projects VA_COPILOT_STATE=$T/copilot-state
unset VA_RUN VA_SUMMARY VA_VISUAL_TIMEOUT_S CLAUDE_JOB_DIR VA_AGENT VA_DETACHED VA_COPILOT_PID ZMX_SESSION \
  SUPACODE_WORKTREE_ID VA_QUEUE_SUMMARY_CAP_S VA_QUEUE_PERMISSION_CAP_S VA_PERMISSION_WAIT_S

# Nothing runs unless the copy's config points at the copy, on port 0, and every command that would
# call a model, play, or touch a tab or zmx session is a stub.
where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN \$VA_VISUAL_PORT")
[[ $where == "$M $R 0" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }
for w in claude copilot supacode afplay ffplay say zmx tailscale; do
  [[ $(/bin/zsh -fc "whence -p $w") == $T/stubs/$w ]] || { print "unsafe: $w is not stubbed"; exit 1 }
done

# The status page's inputs: the saved agents list, a zmx list naming each tabbed session's own pid
# (made-up 6-digit pids no live process has, so the real ps, which isn't stubbed, links nothing else),
# and the saved queue in a scratch home, named by a scratch ~/.claude/home.json: the server runs with
# HOME=$T/home, so it never reads the real home file or queue.
cp $mac/visual/fixtures/agents.json $T/agents.json
mkdir -p $T/home/.claude $T/ai-ops
print -r -- '{"home": "'$T/ai-ops'"}' > $T/home/.claude/home.json
Q=$T/ai-ops/QUEUE.md
print -rl -- $'  name=supa-fx-a1\tpid=900001\tclients=1' $'→ name=supa-fx-a2\tpid=900002\tclients=1' \
  $'  name=supa-fx-a3\tpid=900003\tclients=1' $'  name=supa-fx-b1\tpid=900004\tclients=1' > $T/zmx.list
cp $mac/visual/fixtures/QUEUE.md $Q
# The sidebar's layout: the saved repo, worktree and tab lists (two repos, one with a .claude/worktrees/
# worktree, a repo with no tabs, a worktree under no repo, shell tabs).
mkdir -p $T/sc/tabs
cp $mac/visual/fixtures/supacode-repos.txt $T/sc/repos
cp $mac/visual/fixtures/supacode-worktrees.txt $T/sc/worktrees
sc_ids=(${(f)"$(<$T/sc/worktrees)"}) sc_names=(garden-app empty-repo bird-log beds loose)
for i in {1..$#sc_ids}; do cp $mac/visual/fixtures/supacode-tabs-$sc_names[i].txt $T/sc/tabs/$sc_ids[i]; done
# The fixture's sessions not done, in the status's order (by repo, case-insensitively; oldest first).
FX_SESSIONS="44444444-0000-4000-8000-000000000004 66666666-0000-4000-8000-000000000006 11111111-0000-4000-8000-000000000001 22222222-0000-4000-8000-000000000002 33333333-0000-4000-8000-000000000003"
FX_PLANNER=11111111-0000-4000-8000-000000000001   # in tab supa-fx-a1

pass=0 fail=0
result() { if (( $1 )); then print -r -- "  ok   $2"; (( pass += 1 )); else print -r -- "  FAIL $2: got '${3[1,400]}'"; (( fail += 1 )); fi }
check() { [[ $2 == "$3" ]]; result $(( ! $? )) "$1" "$2" }   # check <what> <value> <expected>: exactly
like() { [[ $2 == ${~3} ]]; result $(( ! $? )) "$1" "$2" }    # like <what> <value> <pattern>: a zsh pattern
there() { [[ -e $1 ]] && print there || print none }

# A transcript whose title is its custom title, set before a later AI title; one with AI titles only.
print -rl -- '{"type":"ai-title","aiTitle":"First AI title","sessionId":"s"}' \
  '{"type":"custom-title","customTitle":"Visual tests","sessionId":"s"}' \
  '{"type":"user","message":{"role":"user","content":"the \"ai-title\" word in a prompt"}}' \
  '{"type":"ai-title","aiTitle":"Later AI title","sessionId":"s"}' > $T/custom.jsonl
print -rl -- '{"type":"ai-title","aiTitle":"First AI title"}' '{"type":"ai-title","aiTitle":"Later AI title"}' \
  '{"type":"ai-title","aiTitle":""}' > $T/ai.jsonl
print -r -- 'I see three ways: keep the pane, use a window, or both. Which one?' > $T/reply
F=$R/visual/supa-t1.json
# visual <start> <transcript>: the reply piped to the copy's va-visual for supa-t1; sets file, logged
# and took (seconds).
visual() {
  rm -f $T/visual.in $T/summary.in
  local t0=$EPOCHREALTIME
  /bin/zsh -f $M/bin/va-visual supa-t1 $1 $2 < $T/reply
  took=$((EPOCHREALTIME - t0))
  file=$(jq -r '"\(.start) \(.result) [\(.title)]"' $F 2>/dev/null)
  logged=$(tail -1 $R/hooks.log 2>/dev/null | jq -r '"\(.event) \(.session) \(.start) \(.result) \(.chars) \(.visual_s | test("^[0-9]+\\.[0-9]$"))"')
}
answer() { print -r -- ${2-reply} > $T/claude.mode; print -r -- "$1" > $T/claude.out }

print "va-visual without the server: no call, no file, no log line"
answer '## Options'
visual 1763150000.5 $T/custom.jsonl
check "no port file: no call" "$(there $T/visual.in)" none
check "no port file: no file" "$(there $F)" none
check "no port file: no log line" "$(there $R/hooks.log)" none
mkdir -p $R/visual
dead=$(/usr/bin/python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
print -r -- $dead > $R/visual/server.port
visual 1763150000.5 $T/custom.jsonl
check "a port nothing answers on: no call" "$(there $T/visual.in)" none
check "a port nothing answers on: no file" "$(there $F)" none
check "a port nothing answers on: no log line" "$(there $R/hooks.log)" none

# A stale Copilot status file from a past Copilot period, as this Mac had on 2026-11-16: Claude Code
# mode never reads it (the status and sidebar checks below), and Copilot mode drops it (its pid isn't
# running).
mkdir -p $R/copilot-sessions
print -r -- '{"pid": 900002, "sessionId": "c-stale", "cwd": "/Users/alex/dev/garden-app", "status": "idle"}' > $R/copilot-sessions/900002.json
print "the server starts on a free port, written to the copy's run/visual/server.port"
check "start" "$(HOME=$T/home /bin/zsh -f $M/bin/va-visual-server start 2>&1)" started
port=$(<$R/visual/server.port)
like "the port is a free one, not 8788" "$port" "<1024-65535>~8788"
check "status" "$(/bin/zsh -f $M/bin/va-visual-server status)" running
check "start again: it runs already" "$(HOME=$T/home /bin/zsh -f $M/bin/va-visual-server start 2>&1)" running
check "/health" "$(curl -s -m 1 http://127.0.0.1:$port/health)" ok

print "va-visual with the server: a reply's visual summary"
answer $'## Options\n\n1. Keep the pane\n2. Use a window\n3. Both'
visual 1763150010.25 $T/custom.jsonl
check "the file: its start, result and the custom title" "$file" "1763150010.25 written [Visual tests]"
check "its markdown, as the model wrote it" "$(jq -r .markdown $F)" $'## Options\n\n1. Keep the pane\n2. Use a window\n3. Both'
check "the log line: its start, result and length" "$logged" "Visual supa-t1 1763150010.25 written 52 true"
like "never the text in the log" "$(tail -1 $R/hooks.log)" "^(*Keep the pane*)"
check "the call: prompts/visual.md as its system prompt, and no other call" "$(there $T/visual.in) $(there $T/summary.in)" "there none"
check "the call: with VA_SUMMARY" "$(<$T/visual.env)" 1
check "the call: the summary model, no tools" "$(<$T/visual.args)" "-p --model opus --effort low --no-session-persistence --safe-mode --tools '' --system-prompt"
check "the call: the reply as its input" "$(<$T/visual.in)" "$(<$T/reply)"
check "its scratch folder is gone" "$(ls -A $R/tmp)" ""
check "nothing left in the folder but the file, the reply and the port" "$(ls -A $R/visual | tr '\n' ' ')" "server.port supa-t1.json supa-t1.reply.json "
R1=$R/visual/supa-t1.reply.json
check "the reply file: its start and title" "$(jq -r '"\(.start) [\(.title)]"' $R1)" "1763150010.25 [Visual tests]"
check "the reply file: the reply exactly as piped" "$(jq -j .markdown $R1; print x)" "$(cat $T/reply; print x)"
visual 1763150011 $T/ai.jsonl
check "AI titles only: the last that isn't empty" "$file" "1763150011 written [Later AI title]"
visual 1763150012 $T/missing.jsonl
check "no transcript: no title" "$file" "1763150012 written []"

print "nothing to show, a failed call and one past the limit: empty markdown"
answer NONE
visual 1763150020 $T/custom.jsonl
check "NONE: empty" "$file" "1763150020 empty [Visual tests]"
check "NONE: no markdown" "$(jq -r .markdown $F)" ""
check "NONE: the log line" "$logged" "Visual supa-t1 1763150020 empty 0 true"
answer '' fail
visual 1763150030 $T/custom.jsonl
check "a failed call: failed" "$file" "1763150030 failed [Visual tests]"
check "a failed call: no markdown" "$(jq -r .markdown $F)" ""
answer '' sleep
VA_VISUAL_TIMEOUT_S=1 visual 1763150040 $T/custom.jsonl
check "past the limit: timeout" "$file" "1763150040 timeout [Visual tests]"
check "past the limit: no markdown" "$(jq -r .markdown $F)" ""
check "past the limit: killed at the limit" "$(( took < 3 ))" 1

print "the newest turn wins"
answer '- newer'
visual 1763150050 $T/custom.jsonl
answer '- older'
visual 1763150045 $T/custom.jsonl
check "an older start writes nothing" "$file $(jq -r .markdown $F)" "1763150050 written [Visual tests] - newer"
check "its log line" "$logged" "Visual supa-t1 1763150045 stale 7 true"
check "nor to the reply file" "$(jq -r .start $R1)" 1763150050
visual 1763150060 $T/custom.jsonl
check "a newer start replaces it" "$file $(jq -r .markdown $F)" "1763150060 written [Visual tests] - older"
check "and the reply file" "$(jq -r .start $R1)" 1763150060

# fixture <session> <title> <markdown>: a visual summary file, moved into place as va-visual does.
fixture() {
  jq -n --arg title "$2" --arg markdown "$3" '{start: 1763150000, title: $title, markdown: $markdown, result: "written"}' \
    > $R/visual/$1.json.tmp && mv -f $R/visual/$1.json.tmp $R/visual/$1.json
}
# stream <name> [<query>]: the event stream, in the background, into <name>.ev.
streams=()
stream() { curl -sN -m 60 "http://127.0.0.1:$port/events${2-}" > $T/$1.ev 2>/dev/null & streams+=($!) }
count() { grep -c '^data: ' $T/$1.ev 2>/dev/null }
# sstream <name> <path>: any event stream, such as /status-events, read as stream reads /events.
sstream() { curl -sN -m 60 "http://127.0.0.1:$port$2" > $T/$1.ev 2>/dev/null & streams+=($!) }
# await <name> <n> [<seconds>]: within that many seconds (default 1), the stream's <n>th event; prints
# it, or nothing when it didn't come.
await() {
  local until=$((EPOCHREALTIME + ${3-1}))
  while (( EPOCHREALTIME < until )); do
    (( $(count $1) >= $2 )) && { grep '^data: ' $T/$1.ev | sed -n "$2s/^data: //p"; return }
    sleep 0.05
  done
}

print "the stream follows the tab in front"
fixture supa-tab1 "Tab one" "- one"
fixture supa-tab2 "Tab two" "- two"
print -r -- TAB1 > $T/front
stream front
check "at once, the tab in front's file" "$(await front 1)" '{"title":"Tab one","markdown":"- one","session":"supa-tab1"}'
print -r -- TAB2 > $T/front
check "another tab in front: its file within 1 s" "$(await front 2)" '{"title":"Tab two","markdown":"- two","session":"supa-tab2"}'
fixture supa-tab2 "Tab two" "- two, again"
check "its file rewritten: the new one within 1 s" "$(await front 3)" '{"title":"Tab two","markdown":"- two, again","session":"supa-tab2"}'
print -r -- TAB3 > $T/front
check "a tab with no file: its session alone within 1 s" "$(await front 4)" '{"session":"supa-tab3"}'
rm -f $T/front
sleep 0.75
check "no answer from Supacode: the last view stays" "$(count front)" 4

print "?session= follows its session, whatever is in front"
print -r -- TAB2 > $T/front
stream pinned '?session=supa-tab1'
check "at once, its file" "$(await pinned 1)" '{"title":"Tab one","markdown":"- one","session":"supa-tab1"}'
print -r -- TAB3 > $T/front
sleep 0.75
check "another tab in front: nothing new" "$(count pinned)" 1
fixture supa-tab1 "Tab one" "- one, again"
check "its file rewritten: the new one within 1 s" "$(await pinned 2)" '{"title":"Tab one","markdown":"- one, again","session":"supa-tab1"}'
stream bad '?session=../visual/supa-tab1'
check "a session name outside the folder: an empty view" "$(await bad 1)" '{}'
kill $streams 2>/dev/null

print "only this Mac's names, and no CORS"
code() { curl -s -m 2 -o /dev/null -w '%{http_code}' "$@" }
check "another Host: 403" "$(code -H "Host: example.com:$port" http://127.0.0.1:$port/health)" 403
check "another Host on the stream: 403" "$(code -H "Host: example.com:$port" http://127.0.0.1:$port/events)" 403
check "127.0.0.1 with another port: 403" "$(code -H "Host: 127.0.0.1:8788" http://127.0.0.1:$port/)" 403
check "localhost: 200" "$(code -H "Host: localhost:$port" http://127.0.0.1:$port/health)" 200
check "no CORS headers" "$(curl -s -m 1 -D - -o /dev/null http://127.0.0.1:$port/health | grep -ci access-control)" 0
like "the page" "$(curl -s -m 1 http://127.0.0.1:$port/)" '*<section id="visual">*'
check "no other vendor file" "$(code http://127.0.0.1:$port/vendor/other.js)" 404

print "the phone: its own listener for tailscale serve (specs/mac-visual-mobile.md, decisions 11 and 12)"
TN=mac.example.ts.net:8443
ME=(-H "Tailscale-User-Login: owner@example.com")   # as tailscale serve sets it for the owner's own devices
# The second listener's port, from its start line (VA_VISUAL_TAILNET_LISTEN=0: any free port).
tport=$(grep -o ' tailnet: listening on 127.0.0.1:[0-9]*' $R/visual-server.log | tail -1 | sed 's/.*://')
check "the second listener started, with the name and the owner's login read from tailscale" \
  "$(grep -c " tailnet: listening on 127.0.0.1:$tport for $TN, owner login found\$" $R/visual-server.log)" 1
P=http://127.0.0.1:$tport
check "the phone's listener: the tailnet Host and the owner's login: 200" "$(code -H "Host: $TN" $ME $P/health)" 200
check "the phone's listener: no login (a tagged device): 403" "$(code -H "Host: $TN" $P/health)" 403
check "the phone's listener: another user's login: 403" "$(code -H "Host: $TN" -H "Tailscale-User-Login: someone@example.com" $P/)" 403
check "the phone's listener: the stream from another user: 403" \
  "$(code -H "Host: $TN" -H "Tailscale-User-Login: someone@example.com" $P/status-events)" 403
check "the phone's listener: the tailnet name on another port or none: 403 403" \
  "$(code -H "Host: mac.example.ts.net:443" $ME $P/health) $(code -H "Host: mac.example.ts.net" $ME $P/health)" "403 403"
check "the phone's listener: a local Host, with or without the login, as a forged one through serve: 403 403 403" \
  "$(code -H "Host: 127.0.0.1:$tport" $P/health) $(code -H "Host: 127.0.0.1:$tport" $ME $P/health) $(code -H "Host: 127.0.0.1:$port" $ME $P/)" \
  "403 403 403"
check "the desk's listener never answers the tailnet Host, the owner's login or not: 403 403" \
  "$(code -H "Host: $TN" $ME http://127.0.0.1:$port/health) $(code -H "Host: $TN" http://127.0.0.1:$port/health)" "403 403"
check "the owner's login is never logged, after requests that carried it" "$(grep -c 'owner@example.com' $R/visual-server.log)" 0
frames() { curl -s -m 2 -D - -o /dev/null "$@" | tr -d '\r' | grep -i -E '^(x-frame-options|content-security-policy):' | sort | tr '\n' ' ' }
check "the page refuses any frame, at the desk" "$(frames http://127.0.0.1:$port/)" \
  "Content-Security-Policy: frame-ancestors 'none' X-Frame-Options: DENY "
check "and on the phone's listener" "$(frames -H "Host: $TN" $ME $P/)" \
  "Content-Security-Policy: frame-ancestors 'none' X-Frame-Options: DENY "
# The page as an installed app (specs/mac-visual-mobile.md, step 9): its manifest and icons behind the
# page's own guards, on both listeners.
ctype() { curl -s -m 2 -o /dev/null -w '%{http_code} %{content_type}' "$@" }
check "the manifest and icons at the desk: 200 with their types" \
  "$(ctype http://127.0.0.1:$port/manifest.webmanifest), $(ctype http://127.0.0.1:$port/icons/icon-192.png), $(ctype http://127.0.0.1:$port/icons/icon-512.png)" \
  "200 application/manifest+json, 200 image/png, 200 image/png"
check "and on the phone's listener, for the owner" \
  "$(ctype -H "Host: $TN" $ME $P/manifest.webmanifest), $(ctype -H "Host: $TN" $ME $P/icons/icon-192.png), $(ctype -H "Host: $TN" $ME $P/icons/icon-512.png)" \
  "200 application/manifest+json, 200 image/png, 200 image/png"
check "the manifest on the phone's listener: no login, another user's, a forged local Host: 403 403 403" \
  "$(code -H "Host: $TN" $P/manifest.webmanifest) $(code -H "Host: $TN" -H "Tailscale-User-Login: someone@example.com" $P/manifest.webmanifest) $(code -H "Host: 127.0.0.1:$port" $ME $P/manifest.webmanifest)" \
  "403 403 403"
check "an icon on the phone's listener: no login, another user's, a forged local Host: 403 403 403" \
  "$(code -H "Host: $TN" $P/icons/icon-512.png) $(code -H "Host: $TN" -H "Tailscale-User-Login: someone@example.com" $P/icons/icon-512.png) $(code -H "Host: 127.0.0.1:$port" $ME $P/icons/icon-512.png)" \
  "403 403 403"
check "the manifest and an icon at the desk with another Host or the tailnet's: 403 403 403 403" \
  "$(code -H "Host: example.com:$port" http://127.0.0.1:$port/manifest.webmanifest) $(code -H "Host: $TN" $ME http://127.0.0.1:$port/manifest.webmanifest) $(code -H "Host: example.com:$port" http://127.0.0.1:$port/icons/icon-192.png) $(code -H "Host: $TN" $ME http://127.0.0.1:$port/icons/icon-192.png)" \
  "403 403 403 403"
check "the manifest: standalone at /, with both icon sizes" \
  "$(curl -s -m 2 http://127.0.0.1:$port/manifest.webmanifest | jq -r '[.display, .start_url, .scope, ([.icons[] | select(.purpose == "any") | .sizes] | join(","))] | join(" ")')" \
  "standalone / / 192x192,512x512"
check "no other icon" "$(code http://127.0.0.1:$port/icons/icon-64.png)" 404

print "POST /focus: a row's tap handed to a stand-in listener on the copy's run/focus.sock"
# The stand-in writes each client's bytes, as sent, to focus.got (the trap's pkill ends it).
print -r -- 'import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
s.listen(1)
while True:
    c, _ = s.accept()
    data = b""
    while True:
        b = c.recv(4096)
        if not b:
            break
        data += b
    c.close()
    with open(sys.argv[2], "ab") as f:
        f.write(data)' > $T/focus-standin.py
focus_post() { curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "$@" http://127.0.0.1:$port/focus }
phone_post() { curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "$@" $P/focus }   # the phone's listener
check "no listener: 503" "$(focus_post -H "Origin: http://127.0.0.1:$port" --data FX-B1)" 503
/usr/bin/python3 -I $T/focus-standin.py $R/focus.sock $T/focus.got &!
repeat 50; do [[ -S $R/focus.sock ]] && break; sleep 0.1; done
UUID=023F3A85-2DFF-4BA8-90FA-828F650460A7
check "the desk's Origin and a UUID: 202" "$(focus_post -H "Origin: http://127.0.0.1:$port" --data $UUID)" 202
check "localhost's: 202" "$(focus_post -H "Host: localhost:$port" -H "Origin: http://localhost:$port" --data FX-B1)" 202
check "the phone's listener, Host, Origin and login: 202" "$(phone_post -H "Host: $TN" -H "Origin: https://$TN" $ME --data FX-A3)" 202
check "the phone's, from another user: 403" \
  "$(phone_post -H "Host: $TN" -H "Origin: https://$TN" -H "Tailscale-User-Login: someone@example.com" --data FX-B1)" 403
check "the phone's listener, a local Host and the desk's Origin: 403" \
  "$(phone_post -H "Host: 127.0.0.1:$port" -H "Origin: http://127.0.0.1:$port" $ME --data FX-B1)" 403
check "the phone's listener, a local Host and the tailnet's Origin: 403" \
  "$(phone_post -H "Host: 127.0.0.1:$tport" -H "Origin: https://$TN" $ME --data FX-B1)" 403
check "the desk's listener, the phone's Host, Origin and login: 403" \
  "$(focus_post -H "Host: $TN" -H "Origin: https://$TN" $ME --data FX-B1)" 403
check "the phone's listener, the other POSTs without its Origin: 403 403 403" \
  "$(for p in page scroll reply-edge; do curl -s -m 3 -o /dev/null -w '%{http_code} ' -X POST -H "Host: $TN" $ME --data up $P/$p; done)" "403 403 403 "
check "no Origin: 403" "$(focus_post --data FX-B1)" 403
check "another site's Origin: 403" "$(focus_post -H "Origin: http://evil.example" --data FX-B1)" 403
check "the phone's Origin over http: 403" "$(phone_post -H "Host: $TN" -H "Origin: http://$TN" $ME --data FX-B1)" 403
check "another Host: 403" "$(focus_post -H "Host: evil.example:$port" -H "Origin: http://evil.example:$port" --data FX-B1)" 403
check "not a tab ID: 400" "$(focus_post -H "Origin: http://127.0.0.1:$port" --data 'A3/../B')" 400
check "65 bytes: 400" "$(focus_post -H "Origin: http://127.0.0.1:$port" --data ${(l:65::a:)})" 400
sleep 0.3
check "the listener got each line once, newline included, and nothing refused" "$(cat $T/focus.got; print x)" \
  $'{"tab":"'$UUID$'"}\n{"tab":"FX-B1"}\n{"tab":"FX-A3"}\nx'
rm -f $T/focus.got

# await_status <jq filter> <expected>: within 5 s, the filter on /status gives expected; prints what
# it gave last.
await_status() {
  local until=$((EPOCHREALTIME + 5)) got
  while true; do
    got=$(curl -s -m 2 http://127.0.0.1:$port/status | jq -rc "$1" 2>/dev/null)
    if [[ $got == "$2" ]] || (( EPOCHREALTIME >= until )); then break; fi
    sleep 0.1
  done
  print -r -- $got
}
# await_like <name> <after> <pattern>: within 5 s, the first of the stream's events after its
# <after>th that matches the zsh pattern; prints it, or the last event when none did.
await_like() {
  local until=$((EPOCHREALTIME + 5)) e last=
  while (( EPOCHREALTIME < until )); do
    for e in "${(@f)$(grep '^data: ' $T/$1.ev | sed -n "$(( $2 + 1 )),\$s/^data: //p")}"; do
      [[ -n $e ]] && last=$e
      [[ $e == ${~3} ]] && { print -r -- $e; return }
    done
    sleep 0.05
  done
  print -r -- $last
}
# post_page <body>: POST /page; prints its answer and HTTP code.
post_page() { curl -s -m 2 -w ' %{http_code}' -X POST --data "$1" http://127.0.0.1:$port/page | tr -d '\n' }

print "the status: the sessions, the voice and the queue, on /status and /status-events"
check "/status: JSON, not cached" \
  "$(curl -s -m 5 -D - -o /dev/null http://127.0.0.1:$port/status | grep -iE '^(content-type|cache-control):' | tr -d '\r' | sort | tr '\n' ' ')" \
  "Cache-Control: no-store Content-Type: application/json; charset=utf-8 "
check "/status: the fixture's sessions, their tabs and the queue's IDs" \
  "$(curl -s -m 5 http://127.0.0.1:$port/status | jq -r '[(.agents_ok | tostring), ([.groups[].sessions[] | "\(.name)=\(.tab)"] | join(" ")), ([.queue.sections[].items[].id] | join(" "))] | join("|")')" \
  "true|Sightings=supa-fx-b1 feeder=null soil-check=null Planner=supa-fx-a1 Watering=supa-fx-a2 Raised beds=supa-fx-a3|VA-90 VA-91 VA-93 AO-1 VA-89 VA-88"
SIDEBAR_ROWS='[.sidebar[] | "\(.repo)/\(.tab)=\(.session)=\(.name)=\(.status)=\(.background // "-")"] | join(" ")'
check "/status's sidebar: no recent-tabs file, Supacode's order, each row's repo, Claude Code tabs only, no counts with no activity file" \
  "$(curl -s -m 5 http://127.0.0.1:$port/status | jq -r $SIDEBAR_ROWS)" \
  "garden-app/FX-A2=supa-fx-a2=Watering=idle=- garden-app/FX-A1=supa-fx-a1=Planner=idle=- Bird-log/FX-B1=supa-fx-b1=Sightings=idle=- garden-app/FX-A3=supa-fx-a3=Raised beds=busy=-"
# The D-pad's order (decision 17): the listener's run/recent-tabs.json first, an ID with no row (a
# closed tab, a shell tab) skipped, then the rest in Supacode's order; an unreadable file is none.
SIDEBAR_ORDER='[.sidebar[] | .tab] | join(" ")'
print -r -- '["FX-A3","GONE-1","SHELL-1","fx-b1"]' > $R/recent-tabs.json
check "run/recent-tabs.json: its order first, unknown IDs skipped, IDs matched by session, then Supacode's" \
  "$(await_status $SIDEBAR_ORDER 'FX-A3 FX-B1 FX-A2 FX-A1')" 'FX-A3 FX-B1 FX-A2 FX-A1'
print -r -- '["FX-A3",' > $R/recent-tabs.json
check "an unreadable run/recent-tabs.json: Supacode's order" \
  "$(await_status $SIDEBAR_ORDER 'FX-A2 FX-A1 FX-B1 FX-A3')" 'FX-A2 FX-A1 FX-B1 FX-A3'
rm -f $R/recent-tabs.json
jq -nc --argjson at $EPOCHSECONDS '{at: $at, tabs: {"supa-fx-a1": {background: 2}, "supa-fx-b1": {background: 0}}}' > $R/tab-activity.json
check "a fresh run/tab-activity.json: each tab's count" \
  "$(await_status '[.sidebar[] | "\(.tab)=\(.background // "-")"] | join(" ")' 'FX-A2=- FX-A1=2 FX-B1=0 FX-A3=-')" 'FX-A2=- FX-A1=2 FX-B1=0 FX-A3=-'
jq -nc --argjson at $(( EPOCHSECONDS - 11 )) '{at: $at, tabs: {"supa-fx-a1": {background: 2}}}' > $R/tab-activity.json
check "one 11 s old: no counts" \
  "$(await_status '[.sidebar[] | .background // "-"] | join(" ")' '- - - -')" '- - - -'
rm -f $R/tab-activity.json
check "the status's agent and context marks, from the copy's config.sh" \
  "$(curl -s -m 5 http://127.0.0.1:$port/status | jq -c '[.agent, .context_marks]')" '["claude",[250000,450000]]'
# Context tokens (step 2): the fixture transcript as Planner's, under the test's VA_CLAUDE_PROJECTS; its
# message text holds a marker that must reach neither the status nor the server's log.
PROJ=$T/projects/-Users-alex-dev-garden-app
mkdir -p $PROJ && cp $mac/visual/fixtures/transcript-context.jsonl $PROJ/$FX_PLANNER.jsonl
check "a tab's context, from its transcript's tail" \
  "$(await_status '[.sidebar[] | "\(.tab)=\(.context // "-")"] | join(" ")' 'FX-A2=- FX-A1=130004 FX-B1=- FX-A3=-')" \
  'FX-A2=- FX-A1=130004 FX-B1=- FX-A3=-'
print -r -- '{"type":"assistant","message":{"model":"m","usage":{"input_tokens":260000,"output_tokens":5}},"isSidechain":false}' >> $PROJ/$FX_PLANNER.jsonl
check "the transcript grows: its new context" \
  "$(await_status '[.sidebar[] | select(.tab == "FX-A1") | .context][0]' 260005)" 260005
check "no marker in the status" "$(curl -s -m 5 http://127.0.0.1:$port/status | grep -c PRIVATE-MARKER)" 0
check "no marker in the server's log" "$(grep -c PRIVATE-MARKER $R/visual-server.log)" 0
check "no context line in the server's log" "$(grep -c ' context: ' $R/visual-server.log)" 0
check "no run/voice-on: voice_on false" "$(await_status .voice_on false)" false
check "no waiting summary: none summary_waiting" "$(await_status '[.groups[].sessions[] | select(.summary_waiting)] | length' 0)" 0
# The status is gathered every 2 s: wait until it has the tab in front set above, so nothing but this
# section's own changes makes a status event.
check "/status: the tab in front" "$(await_status .front supa-tab3)" supa-tab3
sstream status /status-events
check "/status-events: at once, the page, summary with no run/visual/page" "$(await status 1)" '{"page":"summary"}'
like "then the status" "$(await status 2 5)" '{"status":{"voice_on":false,*}'
jq '(.[] | select(.name == "Planner") | .status) = "busy"' $T/agents.json > $T/agents.json.tmp && mv -f $T/agents.json.tmp $T/agents.json
like "a change to the agents list: a status event within 5 s (outcome 1)" "$(await status 3 5)" \
  '{"status":*"name":"Planner","kind":"interactive","status":"busy",*}'
cp $mac/visual/fixtures/agents.json $T/agents.json
like "and back" "$(await status 4 5)" '{"status":*"name":"Planner","kind":"interactive","status":"idle",*}'
: > $R/voice-on
check "run/voice-on written: voice_on true" "$(await_status .voice_on true)" true
rm -f $R/voice-on
check "and removed: false" "$(await_status .voice_on false)" false
mkdir -p $R/waiting/supa-fx-a1 && print -r -- "Made-up summary." > $R/waiting/supa-fx-a1/1.txt
check "a waiting summary in supa-fx-a1: its session alone summary_waiting" \
  "$(await_status '[.groups[].sessions[] | select(.summary_waiting) | .sessionId] | join(" ")' $FX_PLANNER)" $FX_PLANNER
rm -rf $R/waiting/supa-fx-a1
check "and gone: none" "$(await_status '[.groups[].sessions[] | select(.summary_waiting)] | length' 0)" 0
n=$(count status)
awk '{print} /^\| AO-1 /{print "| VA-94 | A row added | | | | 2026-11-15 | |"}' $Q > $T/queue.tmp && mv -f $T/queue.tmp $Q
like "a row added to the queue file: a status event within 5 s" "$(await_like status $n '{"status":*"id":"VA-94"*}')" '{"status":*"id":"VA-94"*}'
cp $mac/visual/fixtures/QUEUE.md $Q
check "and back" "$(await_status '[.queue.sections[].items[].id] | join(" ")' 'VA-90 VA-91 VA-93 AO-1 VA-89 VA-88')" 'VA-90 VA-91 VA-93 AO-1 VA-89 VA-88'
sleep 0.3   # the stream sends that last status within 0.1 s; then nothing changes

print "the window's page: POST /page, and a page event within 1 s"
n=$(count status)
for body want in status status up summary up spoken up reply up status down reply down spoken down summary \
    down status spoken spoken summary summary reply reply summary summary; do
  (( n += 1 ))
  check "$body: $want" "$(post_page $body)" "$want 200"
  check "$body: its page event" "$(await status $n)" "{\"page\":\"$want\"}"
done
check "the page file" "$(<$R/visual/page)" summary
check "another body: 400" "$(post_page left)" "bad page 400"
check "a body past 16 bytes: 400" "$(post_page summarysummarysummary)" "bad page 400"
check "an empty body: 400" "$(post_page '')" "bad page 400"
check "no page event for them" "$(sleep 0.3; count status)" $n
check "/status with another Host: 403" "$(code -H "Host: example.com:$port" http://127.0.0.1:$port/status)" 403
check "/status-events with another Host: 403" "$(code -H "Host: example.com:$port" http://127.0.0.1:$port/status-events)" 403
check "/page with another Host: 403" "$(code -H "Host: example.com:$port" -X POST --data up http://127.0.0.1:$port/page)" 403
check "and the page as it was" "$(<$R/visual/page)" summary

print "the reply page's scroll (AO-12): POST /scroll's left and right as scroll events, POST /reply-edge"
# post_scroll <body>: POST /scroll, as the listener does before a left or right walk; its answer and HTTP code.
post_scroll() { curl -s -m 2 -w ' %{http_code}' -X POST --data "$1" http://127.0.0.1:$port/scroll | tr -d '\n' }
# post_edge <body>: POST /reply-edge, as the page does; prints its answer and HTTP code.
post_edge() { curl -s -m 2 -w ' %{http_code}' -X POST --data "$1" http://127.0.0.1:$port/reply-edge | tr -d '\n' }
# press <body> <answer> <event>: a POST /page answered <answer>, then the stream's next event is <event>.
press() {
  (( n += 1 ))
  check "$1: $2" "$(post_page $1)" "$2 200"
  check "$1: its event" "$(await status $n)" "$3"
}
# swipe <body> <answer> <event>: the same for POST /scroll.
swipe() {
  (( n += 1 ))
  check "$1: $2" "$(post_scroll $1)" "$2 200"
  check "$1: its event" "$(await status $n)" "$3"
}
press reply reply '{"page":"reply"}'
check "a window open, no edge yet: right walks" "$(post_scroll right)" "no 200"   # an older page sends none
check "a window open, no edge yet: left walks" "$(post_scroll left)" "no 200"
check "an edge: ok" "$(post_edge neither)" "ok 200"
swipe right up '{"scroll":"up"}'
swipe left down '{"scroll":"down"}'
check "a scroll leaves the page file" "$(<$R/visual/page)" reply
post_edge end > /dev/null
check "at the end, left: end" "$(post_scroll left)" "end 200"
swipe right up '{"scroll":"up"}'   # away from the end, a scroll
post_edge top > /dev/null
check "at the top, right: top" "$(post_scroll right)" "top 200"
swipe left down '{"scroll":"down"}'
post_edge both > /dev/null   # too short to scroll
check "too short, right: top" "$(post_scroll right)" "top 200"
check "too short, left: end" "$(post_scroll left)" "end 200"
post_edge norow > /dev/null   # the view's tab has no row: "Not a Claude Code tab"
check "a tab with no row, right: no" "$(post_scroll right)" "no 200"
check "a tab with no row, left: no" "$(post_scroll left)" "no 200"
check "no event at an edge or with no row, nor a page change" "$(sleep 0.3; count status) $(<$R/visual/page)" "$n reply"
post_edge neither > /dev/null
press up status '{"page":"status"}'   # up and down switch page on the reply page, as before
press reply reply '{"page":"reply"}'
press down spoken '{"page":"spoken"}'
for body want in status status up summary up spoken down summary; do   # every other page: no scroll
  press $body $want "{\"page\":\"$want\"}"
  check "$want, left: no" "$(post_scroll left)" "no 200"
  check "$want, right: no" "$(post_scroll right)" "no 200"
done
check "up or down never scrolls: 400" "$(post_scroll up) $(post_scroll down)" "bad press 400 bad press 400"
check "an empty press: 400" "$(post_scroll '')" "bad press 400"
check "another edge: 400" "$(post_edge middle)" "bad edge 400"
check "/scroll with another Host: 403" "$(code -H "Host: example.com:$port" -X POST --data left http://127.0.0.1:$port/scroll)" 403
check "/reply-edge with another Host: 403" "$(code -H "Host: example.com:$port" -X POST --data end http://127.0.0.1:$port/reply-edge)" 403
check "no event for them" "$(sleep 0.3; count status)" $n
press reply reply '{"page":"reply"}'
post_edge end > /dev/null
kill $streams 2>/dev/null
sleep 0.3
check "no window open: right walks the tabs" "$(post_scroll right)" "no 200"
check "no window open: left walks the tabs" "$(post_scroll left)" "no 200"
check "no window open: up switches page" "$(post_page up)" "status 200"
check "and its page file" "$(<$R/visual/page)" status
rm -f $R/visual/page

print "the page, in headless Chrome"
if [[ -r $mac/visual/vendor/marked.min.js && -r $mac/visual/vendor/mermaid.min.js ]]; then
  check "the copy serves marked" "$(code http://127.0.0.1:$port/vendor/marked.min.js)" 200
  check "the copy serves mermaid" "$(code http://127.0.0.1:$port/vendor/mermaid.min.js)" 200
  chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  # page <session>: headless Chrome's DOM of the page pinned to that session, in check mode; sets
  # dump, rc and page_s.
  # An empty session follows the tab in front; PAGE_SIZE=<w>,<h> sets the window's size.
  page() {
    local profile=$(mktemp -d $T/chrome.XXXXXX) t0=$EPOCHREALTIME
    dump=$(perl -e 'alarm 30; exec @ARGV' $chrome --headless --disable-gpu --user-data-dir=$profile \
      ${PAGE_SIZE:+--window-size=$PAGE_SIZE} \
      --virtual-time-budget=5000 --dump-dom "http://127.0.0.1:$port/?session=$1&once=1" 2> $profile.err)
    rc=$? page_s=$(printf '%.1f' $((EPOCHREALTIME - t0)))
  }
  done_in() { like "$1: finished within 30 s" "$rc ${page_s}s" "0 <0-29>.<->s" }
  tags() { print -r -- $dump | grep -o "$1" | wc -l | tr -d ' ' }   # tags <start of a tag>: how many in the dump
  # srows: the sidebar's rows in the dump, each its session, with * for the highlighted one.
  srows() { print -r -- $dump | perl -ne 'while (/<li class="tab" data-session="([^"]*)"(?: data-tab="[^"]*")?( data-front="1")?/g) { print $1, ($2 ? "*" : ""), " " }' }
  # srow <session>: that row's text; attr <element's start> <name>: an attribute of the first such element.
  srow() { print -r -- $dump | perl -0ne 'print $1 if m{<li class="tab" data-session="\Q'$1'\E"[^>]*>(.*?)</li>}s' | sed -e 's/<[^>]*>/ /g' -e 's/  */ /g' -e 's/^ //' -e 's/ $//' }
  attr() { print -r -- $dump | perl -ne 'if (m{\Q'$1'\E[^>]*?\b'$2'="([^"]*)"}) { print $1; exit }' }
  fixture fx-list "Fixture list" $'## Options\n\n1. Keep the pane\n2. Use a window\n3. Both'
  fixture fx-table "Fixture table" $'## Engines\n\n| Engine | Start |\n|---|---|\n| eleven | fast |\n| say | at once |'
  fixture fx-mermaid "Fixture diagram" $'## Flow\n\n```mermaid\nflowchart LR\n  A["Take"] --> B["Whisper"] --> C["Claude"]\n```'
  fixture fx-broken "Fixture broken" $'## Flow\n\n```mermaid\nbrokenword is not a diagram --> {{{\n```'
  fixture fx-script "Fixture script" $'## Script\n\n<script>alert(1)</script>\n\nAfter the script.'
  fixture fx-zmx "Fixture zmx" $'Each tab is a <zmx session> of its own.'
  # An inline kbd or code tag made marked 12 pass the rest through raw, and the browser closed the
  # unfinished img with the next tag's > (the review of 2026-11-14): its handler ran.
  fixture fx-raw "Fixture raw" $'- Press <kbd> then <img src=x onerror=document.documentElement.dataset.ran=1//\n- Then <code> <img src=x onerror=document.documentElement.dataset.ran=2>'
  fixture fx-empty "Fixture title" ''
  page fx-list; done_in list
  like "list: the title" "$dump" '*<header id="title">Fixture list</header>*'
  check "list: three <li> items" "$(tags '<li>')" 3
  like "list: in order" "$dump" '*<li>Keep the pane</li>*<li>Use a window</li>*<li>Both</li>*'
  page fx-table; done_in table
  like "table: a <table>" "$dump" '*<table>*<td>eleven</td>*<td>at once</td>*</table>*'
  page fx-mermaid; done_in diagram
  like "diagram: an <svg>" "$dump" '*<div class="diagram"*><svg*Whisper*</svg></div>*'
  like "diagram: no block left as text" "$dump" '^(*<code class="language-mermaid">*)'
  page fx-broken; done_in "broken diagram"
  check "broken diagram: no <svg>" "$(tags '<svg')" 0
  like "broken diagram: its text" "$dump" '*<code class="language-mermaid">brokenword is not a diagram --&gt; {{{*'
  page fx-script; done_in script
  like "script: shown as text" "$dump" '*&lt;script&gt;alert\(1\)&lt;/script&gt;*After the script.*'
  like "script: no script element from it" "$dump" '^(*<script>alert*)'
  check "script: only the page's three scripts" "$(tags '<script')" 3
  page fx-zmx; done_in zmx
  like "zmx: <zmx session> as text" "$dump" '*Each tab is a &lt;zmx session&gt; of its own.*'
  check "zmx: no zmx element" "$(tags '<zmx')" 0
  page fx-raw; done_in "raw tags"
  check "raw tags: no img or kbd element" "$(tags '<img') $(tags '<kbd')" "0 0"
  like "raw tags: shown as text" "$dump" '*<li>Press &lt;kbd&gt; then &lt;img src=x onerror=*<li>Then &lt;code&gt; &lt;img src=x*'
  like "raw tags: no handler ran" "$dump" '^(*data-ran=*)'
  page fx-empty; done_in empty
  like "empty: the title alone" "$dump" '*<header id="title">Fixture title</header><div id="body"></div>*'
  page fx-none; done_in "no file"
  like "no file: an empty page" "$dump" '*<header id="title"></header><div id="body"></div>*'

  # row <sessionId>: that session's row on the status page, as its text.
  row() { print -r -- $dump | perl -0ne 'print $1 if m{<li class="session" data-session="\Q'$1'\E">(.*?)</li>}s' | sed -e 's/<[^>]*>//g' }
  ids() { print -r -- $dump | grep -o "$1=\"[^\"]*\"" | sed -e "s/^$1=//" -e 's/"//g' | tr '\n' ' ' }
  print -r -- FX-A2 > $T/front
  check "the tab in front for the status page" "$(await_status .front supa-fx-a2)" supa-fx-a2
  page fx-none; done_in "status page"
  like "status page: summary shows, with no run/visual/page" "$dump" '*<main id="page" data-page="summary"[ >]*'
  check "status page: one row per session not done, in order" "$(ids 'class="session" data-session')" "$FX_SESSIONS "
  like "status page: Voice off" "$dump" '*<p id="voice">Voice off</p>*'
  check "status page: each row" "$(for s in ${=FX_SESSIONS}; do print -rn -- "$(row $s)|"; done)" \
    "Sightings · idle|feeder · waiting · worker|Planner · idle|Watering · idle · in front|Raised beds · busy|"
  like "status page: each repo, case-insensitively" "$dump" '*<h2>Bird-log</h2>*<h2>garden-app</h2>*'
  # A row's marks follow " · "; the bare words are also in the page's own script.
  check "status page: no summary waiting yet" "$(tags '· summary waiting')" 0
  check "queue: one row per open item, in the file's order" "$(ids data-id)" "VA-90 VA-91 VA-93 AO-1 "
  like "queue: each item's ID and title" "$dump" '*<li class="item" data-id="VA-91"><span class="id">VA-91</span><span class="title"> Calendar by voice</span></li>*'
  like "queue: an owner after the title" "$dump" '*<li class="item" data-id="VA-90"><span class="id">VA-90</span><span class="title"> Headset battery warning</span><span class="owner"> · coo battery</span></li>*'
  like "queue: the open sections, and None. for an empty one" "$dump" \
    '*<h2>In Progress</h2>*<h2>Blocked</h2><p>None.</p><h2>Todo</h2>*<h2>Backlog</h2>*'
  like "queue: Done and Canceled as counts" "$dump" '*<p class="closed">Done 1 · Canceled 1</p>*'
  check "queue: no closed item's row" "$(tags 'data-id="VA-8[89]"')" 0
  page "fx-none&view=compact"; done_in "compact view"
  like "compact: the view and its switch" "$dump" '*<section id="status" data-view="compact">*<button id="view-switch" type="button">Detailed</button>*'
  check "compact: no done worker, no queue table row" "$(tags 'data-session="5555')|$(tags '<tr data-id=')" "0|0"
  page "fx-none&view=detailed"; done_in "detailed view"
  like "detailed: the view and its switch" "$dump" '*<section id="status" data-view="detailed">*<button id="view-switch" type="button">Compact</button>*'
  check "detailed: every session, the done worker too, in order" "$(ids 'class="session" data-session')" \
    "44444444-0000-4000-8000-000000000004 66666666-0000-4000-8000-000000000006 55555555-0000-4000-8000-000000000005 $FX_SESSIONS[(w)3,-1] "
  like "detailed: the done worker, marked done, with its kind, worktree and run time" \
    "$(row 55555555-0000-4000-8000-000000000005)" 'soil-check · idle · worker · done · background · worktree soil · <-> [dh] <-> *'
  like "detailed: the waiting session's permission prompt" "$(row 66666666-0000-4000-8000-000000000006)" \
    'feeder · waiting · worker · background · worktree feeder · * · waiting for permission prompt'
  like "detailed: a session in no worktree" "$(row $FX_PLANNER)" 'Planner · idle · interactive · <-> [dh] <-> *'
  check "detailed: a <tr data-id= for every queue item" "$(ids 'tr data-id')" "VA-90 VA-91 VA-93 AO-1 VA-89 VA-88 "
  like "detailed: every column, as text" "$dump" \
    '*<tr data-id="VA-93"><td>VA-93</td><td>Both products at once</td><td>life-ops</td><td>both</td><td>VA-90, VA-91</td><td></td><td>2026-11-13</td><td></td></tr>*'
  like "detailed: the owner, and the Owner column" "$dump" \
    '*<th>Blocked by</th><th>Owner</th><th>Added</th>*<td>coo battery</td><td>2026-11-12</td>*'
  like "detailed: a table with no Owner column, its cell empty" "$dump" \
    '*<tr data-id="VA-89"><td>VA-89</td><td>Pair the second controller</td><td>voice-actions</td><td>pairing</td><td></td><td></td><td>2026-11-11</td><td>Done and archived</td></tr>*'
  like "detailed: the closed sections' counts" "$dump" '*<h2>Done · 1</h2>*<h2>Canceled · 1</h2>*'
  awk '{print} /^\| VA-89 /{for (n = 70; n <= 80; n++) print "| VA-" n " | Done " n " | voice-actions | | | 2026-11-10 | |"}' \
    $mac/visual/fixtures/QUEUE.md > $T/queue.tmp && mv -f $T/queue.tmp $Q
  check "a queue with 12 Done rows" "$(await_status '[.queue.sections[] | select(.name == "Done") | .items | length] | .[0]' 12)" 12
  page "fx-none&view=detailed"; done_in "detailed view, 12 done"
  check "detailed: Done's 10 newest rows" "$(ids 'tr data-id' | cut -d' ' -f5-)" "VA-89 VA-70 VA-71 VA-72 VA-73 VA-74 VA-75 VA-76 VA-77 VA-78 VA-88 "
  like "detailed: and its count" "$dump" '*<h2>Done · 12</h2>*'
  cp $mac/visual/fixtures/QUEUE.md $Q
  : > $R/voice-on
  mkdir -p $R/waiting/supa-fx-a1 && print -r -- "Made-up summary." > $R/waiting/supa-fx-a1/1.txt
  rm -f $Q
  check "the status with voice on, a waiting summary and no queue file" \
    "$(await_status '[.voice_on, ([.groups[].sessions[] | select(.summary_waiting) | .name] | join(" ")), .queue] | map(tostring) | join(" ")' 'true Planner null')" \
    "true Planner null"
  page fx-none; done_in "status page, changed"
  like "status page: Voice on" "$dump" '*<p id="voice">Voice on</p>*'
  check "status page: the waiting summary's row" "$(row $FX_PLANNER)" "Planner · idle · summary waiting"
  check "status page: no other row has one" "$(tags '· summary waiting')" 1
  like "queue: No queue file." "$dump" '*<div id="queue"><p>No queue file.</p></div>*'
  cp $mac/visual/fixtures/QUEUE.md $Q
  check "the queue back" "$(await_status '[.queue.sections[].items[].id] | join(" ")' 'VA-90 VA-91 VA-93 AO-1 VA-89 VA-88')" 'VA-90 VA-91 VA-93 AO-1 VA-89 VA-88'
  mv $T/home/.claude/home.json $T/home.json.held
  check "no home file: no queue" "$(await_status '.queue | tostring' null)" null
  print -r -- '{"home": ""}' > $T/home/.claude/home.json
  check "a home file with no home: no queue" "$(await_status '.queue | tostring' null)" null
  mv -f $T/home.json.held $T/home/.claude/home.json
  rm -f $Q
  print -r -- 'claude: not a list' > $T/agents.json
  check "agents that fail: agents_ok false" "$(await_status .agents_ok false)" false
  page fx-none; done_in "status page, no agents"
  like "status page: Can't list sessions." "$dump" "*<div id=\"sessions\"><p>Can't list sessions.</p></div>*"
  check "agents that fail: no sidebar, not an empty one" "$(await_status .sidebar null)" null
  page supa-fx-a2; done_in "a Claude Code tab with the agents failing"
  check "agents that fail: no tab blanked, no row" "$(attr '<main id="page"' data-norow)|$(srows)" "|"
  rm -rf $R/voice-on $R/waiting/supa-fx-a1
  cp $mac/visual/fixtures/agents.json $T/agents.json
  cp $mac/visual/fixtures/QUEUE.md $Q

  # The reply and spoken pages, for the tab in front, supa-fx-a2.
  # reply_fixture <session> <markdown>: a reply file, moved into place as va-visual does.
  reply_fixture() {
    jq -n --arg markdown "$2" '{start: 1763150000, title: "Fixture reply", markdown: $markdown}' \
      > $R/visual/$1.reply.json.tmp && mv -f $R/visual/$1.reply.json.tmp $R/visual/$1.reply.json
  }
  check "the agents list back" "$(await_status .agents_ok true)" true
  page fx-none; done_in "no reply, nothing spoken"
  like "reply page: No reply yet." "$dump" '*<div id="reply-body" tabindex="-1">No reply yet.</div>*'
  like "spoken page: Nothing spoken yet." "$dump" '*<p id="spoken-heard"></p><div id="spoken-text">Nothing spoken yet.</div>*'
  like "spoken page: no session in the tab, no name or status" "$dump" '*<h1 id="spoken-tab"></h1><p id="spoken-state"></p>*'
  page supa-fx-a3; done_in "a busy tab"
  like "spoken page: a busy tab's name, Working" "$dump" '*<h1 id="spoken-tab">Raised beds</h1><p id="spoken-state">Working</p>*'
  jq '(.[] | select(.name == "Sightings")) += {status: "waiting", waitingFor: "permission prompt"}' \
    $mac/visual/fixtures/agents.json > $T/agents.tmp && mv -f $T/agents.tmp $T/agents.json
  check "a tab's session waiting" "$(await_status '[.groups[].sessions[] | select(.tab == "supa-fx-b1") | .status][0]' waiting)" waiting
  page supa-fx-b1; done_in "a waiting tab"
  like "spoken page: a waiting tab's name, and what it waits for" "$dump" '*<h1 id="spoken-tab">Sightings</h1><p id="spoken-state">Waiting for permission prompt</p>*'
  cp $mac/visual/fixtures/agents.json $T/agents.json
  check "the agents list as saved" "$(await_status '[.groups[].sessions[] | select(.tab == "supa-fx-b1") | .status][0]' idle)" idle
  reply_fixture supa-fx-a2 "$(for i in {1..60}; do print -r -- "$i. Line $i of a long reply"; done)"
  check "POST /page reply" "$(post_page reply)" "reply 200"
  page supa-fx-a2; done_in "long reply"
  like "reply page: shown" "$dump" '*<main id="page" data-page="reply"[ >]*'
  like "reply page: at its top, not scrolled" "$dump" '*<section id="reply" data-at-end="0" data-scrolled="0" data-edge="top">*'
  like "reply page: its title and lines" "$dump" '*<header id="reply-title">Fixture reply</header>*<li>Line 1 of a long reply</li>*<li>Line 60 of a long reply</li>*'
  reply_fixture supa-fx-a2 $'## Script\n\n<script>document.documentElement.dataset.ran=1</script>\n\nThen <img src=x onerror=document.documentElement.dataset.ran=2> after.\n\n```mermaid\nflowchart LR\n  A --> B\n```'
  page supa-fx-a2; done_in "reply script"
  like "reply: <script> shown as text" "$dump" '*&lt;script&gt;document.documentElement.dataset.ran=1&lt;/script&gt;*'
  check "reply: only the page's three scripts, no img" "$(tags '<script') $(tags '<img')" "3 0"
  like "reply: no handler ran" "$dump" '^(*data-ran=*)'
  like "reply: a mermaid block stays as code" "$dump" '*<div id="reply-body"*<code class="language-mermaid">flowchart LR*'
  check "reply: no diagram" "$(tags '<svg')" 0
  # The D-pad's scroll on a live page, its status stream open (fixtures/reply-scroll.mjs, 1200x800).
  if command -v node > /dev/null; then
    reply_fixture supa-fx-a2 "$(for i in {1..80}; do print -r -- "$i. Line $i of a long reply"; done)"
    scroll_out=$(node $mac/test/fixtures/reply-scroll.mjs $chrome $(mktemp -d $T/chrome.XXXXXX) $port supa-fx-a2 \
      $R/visual/supa-fx-a2.reply.json 2>&1)
    # scroll_step <step> <expected>: that step's line of the script's output.
    scroll_step() { check "live reply page, $1" "$(print -r -- $scroll_out | sed -n "s/^$1: //p")" "$2" }
    scroll_step opened "reply top"   # at its top (Curtis, 2026-11-17, 20:39)
    scroll_step left "down reply neither"
    scroll_step "left by" "five lines"
    scroll_step "left glides" "yes"
    scroll_step right "up reply top"
    scroll_step "right at the top" "top reply unmoved"
    scroll_step "three quick lefts" "down down down, 15 lines"
    scroll_step "the press after the top" "up up up, then top reply top"
    scroll_step up "status status"
    scroll_step down "spoken spoken"
    scroll_step "left at the end" "end reply unmoved"
    scroll_step "right on the summary page" "no summary"
    scroll_step "no row" "reply norow no no"
    scroll_step "row back" "top top"
    scroll_step short "reply both"
    scroll_step "short presses" "top end reply"
  else
    print "  (no node: the live reply page's scroll skipped)"
  fi
  check "POST /page summary" "$(post_page summary)" "summary 200"
  mkdir -p $R/tmp/supa-fx-a2
  print -r -- '{"engine":"say","format":"aiff","text":"Last one."}' > $R/tmp/supa-fx-a2/last.json
  stream spoken '?session=supa-fx-a2'
  like "spoken view: last.json's text, heard" "$(await spoken 1)" '*"spoken":{"text":"Last one.","heard":true}*'
  page supa-fx-a2; done_in "last spoken"
  like "spoken page: Last spoken" "$dump" '*<p id="spoken-heard">Last spoken</p><div id="spoken-text">Last one.</div>*'
  like "spoken page: the tab's name, Idle" "$dump" '*<h1 id="spoken-tab">Watering</h1><p id="spoken-state">Idle</p>*'
  mkdir -p $R/waiting/supa-fx-a2 && print -r -- "Newer one." > $R/waiting/supa-fx-a2/2.txt
  like "a waiting summary: the newer one, not heard, within 1 s" "$(await spoken 2)" '*"spoken":{"text":"Newer one.\n","heard":false}*'
  page supa-fx-a2; done_in "not heard yet"
  like "spoken page: Not heard yet" "$dump" $'*<p id="spoken-heard">Not heard yet</p><div id="spoken-text">Newer one.\n</div>*'
  print -r -- 'Say <b>this</b> plainly.' > $R/waiting/supa-fx-a2/3.txt
  check "a newer waiting summary within 1 s" "$(await spoken 3 | jq -r .spoken.text)" 'Say <b>this</b> plainly.'
  page supa-fx-a2; done_in "a tag in the text"
  like "spoken page: <b> as text" "$dump" '*<div id="spoken-text">Say &lt;b&gt;this&lt;/b&gt; plainly.*'
  check "POST /page spoken" "$(post_page spoken)" "spoken 200"
  page supa-fx-a2; done_in "a short summary shown"
  like "spoken page: a short one at its full size" "$dump" '*<div id="spoken-text">Say &lt;b&gt;this&lt;/b&gt; plainly.*'
  for i in {1..20}; do print -rn -- "Sentence $i of a summary asked for in detail. "; done > $R/waiting/supa-fx-a2/4.txt
  check "a long waiting summary within 1 s" "$(await spoken 4 | jq -r '.spoken.text | split(" ") | length')" 181
  page supa-fx-a2; done_in "a long summary shown"
  like "spoken page: a long one's type made smaller to fit" "$dump" '*<div id="spoken-text" style="font-size: <->(|.<->)px;">Sentence 1 of*'
  # The word highlight (VA-50, VA-93): va-speak's run/playing.json, as a stream writes it, for the
  # waiting summary shown. While the .part downloads, a length estimated from the summary's
  # characters at the default 15 a second (the copy's run/ has no rate file yet).
  waiting5=$R/waiting/supa-fx-a2/5.txt saved=$R/tmp/supa-fx-a2
  print -rn -- 'One two three four five six seven eight.' > $waiting5
  check "a short waiting summary within 1 s" "$(await spoken 5 | jq -r .spoken.text)" 'One two three four five six seven eight.'
  playing_json() {  # playing_json <pid> <started> <file> <waiting file>
    jq -nc --argjson pid $1 --argjson started $2 --arg file $3 --arg w $4 \
      '{pid: $pid, players: [2], session: "supa-fx-a2", file: $file, start_s: 0, started: $started, lead_ms: 250, waiting: [$w]}' \
      > $R/playing.json.tmp && mv -f $R/playing.json.tmp $R/playing.json   # moved into place, as va-speak's playing()
  }
  word() { print -r -- ${${dump#*data-word=\"}%%\"*} }   # the page's marked word, from the dump
  # 30 s into a stream still downloading: its 41 characters are 2.73 s, so its last word stays marked.
  head -c 48000 /dev/zero > $saved/last.pcm.part
  playing_json 1 $(( EPOCHREALTIME - 30 )) $saved/last.pcm.part $waiting5
  like "still downloading: an estimated length within 1 s" "$(await spoken 6 | jq -c .spoken.playing)" \
    '{"started":<->.<->,"start_s":0,"lead_ms":250,"length_s":2.733<->,"estimated":true}'
  page supa-fx-a2; done_in "a stream past its estimate"
  check "spoken page: past the estimate, the last word marked, the others dimmed" \
    "$(word) $(tags 'class="past"') $(tags 'class="now"')" "7 7 1"
  # A complete file (a resume's): its length at once. 60 s of pcm.
  # Each step leaves one view: the file written while pid 1's .part still downloads, then pid 2.
  head -c $(( 60 * 48000 )) /dev/zero > $saved/last.pcm
  playing_json 2 $(( EPOCHREALTIME - 30 )) $saved/last.pcm $waiting5
  rm -f $saved/last.pcm.part
  like "a complete file: its timing within 1 s" "$(await spoken 7 | jq -c .spoken.playing)" \
    '{"started":<->.<->,"start_s":0,"lead_ms":250,"length_s":60(|.0)}'
  page supa-fx-a2; done_in "a summary playing"
  # Half-way through 60 s, the fifth of eight words, give or take the page's few seconds.
  like "spoken page: a word marked, mid-way" "$dump" '*<div id="spoken-text" data-word="<3-5>">*'
  check "spoken page: the words before it dimmed, one marked" "$(tags 'class="past"') $(tags 'class="now"')" "$(word) 1"
  # A newer turn's summary queued mid-playback: the page stays on the one being heard, its file
  # removed by that turn's Stop hook included, until playing.json goes.
  print -rn -- 'Another one.' > $R/waiting/supa-fx-a2/6.txt
  sleep 0.75
  check "a summary queued mid-playback: no new view" "$(count spoken)" 7
  page supa-fx-a2; done_in "a summary queued mid-playback"
  like "spoken page: still the one playing, a word marked" "$dump" \
    '*<div id="spoken-text" data-word="<3-6>"><span class="past">One</span>*'
  rm -f $waiting5
  playing_json 2 $(( EPOCHREALTIME - 70 )) $saved/last.pcm $waiting5
  check "its file removed, past its end: still the one playing" "$(await spoken 8 | jq -r .spoken.text)" \
    'One two three four five six seven eight.'
  page supa-fx-a2; done_in "past the end"
  like "spoken page: past the end, plain text" "$dump" '*<div id="spoken-text">One two three four five six seven eight.</div>*'
  rm -f $R/playing.json   # the queued one after the 2 s grace (HEARD_GRACE_S), for a resume's gap
  check "played: the playing one kept for the grace, no timing" "$(await spoken 9 | jq -c '[.spoken.text, .spoken.playing]')" \
    '["One two three four five six seven eight.",null]'
  check "then the queued one, within 3 s" "$(await spoken 10 3 | jq -c '[.spoken.text, .spoken.playing]')" \
    '["Another one.",null]'
  page supa-fx-a2; done_in "another summary shown"
  like "spoken page: the queued one shown, plain text" "$dump" '*<div id="spoken-text">Another one.</div>*'
  # A fresh stream (VA-93): 60 words of 4 characters, an estimated 16 s, marked from its start while
  # it downloads. Its real length, 240 s, arrives 2 s in (or once that page is read, if later); the
  # mark goes on from where it was then, slowed onto the real length, neither back (the real length
  # alone would put it a word or two in) nor on at the estimate's pace (twenty or more). The page's
  # clock runs up to 5 s ahead (--virtual-time-budget), so the first page's word isn't compared.
  waiting7=$R/waiting/supa-fx-a2/7.txt
  for i in {10..69}; do print -rn -- "w$i "; done > $waiting7
  check "a 60-word summary within 1 s" "$(await spoken 11 | jq -r '.spoken.text | split(" ") | length')" 61
  head -c 4800 /dev/zero > $saved/last.pcm.part
  started=$EPOCHREALTIME
  playing_json 3 $started $saved/last.pcm.part $waiting7
  like "a fresh stream: its estimate within 1 s" "$(await spoken 12 | jq -c .spoken.playing)" \
    '{"started":<->.<->,"start_s":0,"lead_ms":250,"length_s":16(|.0),"estimated":true}'
  page supa-fx-a2; done_in "a fresh stream"
  first=$(word)
  like "spoken page: a fresh stream, a word marked before its length is known" "$first $(there $saved/last.pcm.part)" \
    '<0-59> there'
  (( EPOCHREALTIME < started + 2 )) && sleep $(( started + 2 - EPOCHREALTIME ))
  head -c $(( 240 * 48000 )) /dev/zero > $saved/last.pcm.part && mv -f $saved/last.pcm.part $saved/last.pcm
  handed=$(await spoken 13)
  like "its real length within 1 s, from where the estimate was" \
    "$(jq -c '.spoken.playing | [.length_s, .estimated, .from_s > 1.5, .from_share == ([.from_s / 16, .from_s / 240 + 0.15] | min)]' <<< $handed)" \
    '\[240(|.0),null,true,true\]'
  page supa-fx-a2; done_in "the stream handed over"
  from_word=$(jq '.spoken.playing.from_share * 60 | floor' <<< $handed)
  check "spoken page: after the handover, on from where it was, slowed" \
    "$(( $(word) >= from_word && $(word) <= from_word + 3 ))" 1
  print -r -- "       (first $first, handed over at word $from_word, then $(word); $(jq '.spoken.playing.from_s * 100 | round / 100' <<< $handed) s in)"
  # Mac mode (Curtis, 2026-11-17, 20:43): the phone plays the summary and no audio is saved here, so
  # va-speak's playing.json has no file and no lead, and the length is the estimate throughout, on
  # both listeners; out of Mac mode such a file gives no timing, as before.
  waiting8=$R/waiting/supa-fx-a2/8.txt
  for i in {10..69}; do print -rn -- "m$i "; done > $waiting8
  mkdir -p $R/remote && : > $R/remote/active
  jq -nc --argjson started $EPOCHREALTIME --arg w $waiting8 \
    '{pid: 4, players: [], session: "supa-fx-a2", file: "", start_s: 0, started: $started, lead_ms: 0, waiting: [$w]}' \
    > $R/playing.json.tmp && mv -f $R/playing.json.tmp $R/playing.json
  like "Mac mode: the phone's summary, an estimated length with no lead, within 1 s" \
    "$(await spoken 14 | jq -c '[(.spoken.text | startswith("m10 ")), .spoken.playing]')" \
    '\[true,{"started":<->.<->,"start_s":0,"lead_ms":0,"length_s":<->(|.<->),"estimated":true}\]'
  check "Mac mode: the same on the phone's listener" \
    "$(curl -sN -m 2 -H "Host: $TN" $ME "$P/events?session=supa-fx-a2" | head -1 | sed 's/^data: //' | jq -c '[(.spoken.text | startswith("m10 ")), .spoken.playing.estimated, .spoken.playing.lead_ms]')" \
    '[true,true,0]'
  if command -v node > /dev/null; then   # the highlight moving in the phone layout (fixtures/phone-highlight.mjs)
    hl_out=$(node $mac/test/fixtures/phone-highlight.mjs $chrome $(mktemp -d $T/chrome.XXXXXX) $port supa-fx-a2 2>&1)
    like "Mac mode, the phone layout at 412x915: the spoken view's highlight moving" "$hl_out" 'highlight: spoken <-> <-> moving'
    print -r -- "       ($hl_out)"
  fi
  rm -f $R/remote/active
  check "out of Mac mode: no timing for a summary with no audio here" "$(await spoken 15 | jq -c .spoken.playing)" null
  kill $streams 2>/dev/null

  print "the tab sidebar on the page"
  jq -nc --argjson at $EPOCHSECONDS '{at: $at, tabs: {"supa-fx-a1": {background: 2}, "supa-fx-a3": {background: 0}}}' > $R/tab-activity.json
  check "a fresh count for the page" "$(await_status '[.sidebar[] | .background // "-"] | join(" ")' '- 2 - 0')" '- 2 - 0'
  check "POST /page spoken" "$(post_page spoken)" "spoken 200"
  PAGE_SIZE=1920,1080 page supa-fx-a2; done_in "the sidebar on the spoken page"
  check "spoken: the sidebar shown" "$(attr '<nav id="sidebar"' data-shown)" 1
  check "spoken: no recent-tabs file, the rows in Supacode's order, the view's tab highlighted" "$(srows)" "supa-fx-a2* supa-fx-a1 supa-fx-b1 supa-fx-a3 "
  check "spoken: one list, no repo headings" \
    "$(print -r -- $dump | perl -0ne 'if (m{<nav id="sidebar"[^>]*>(.*?)</nav>}s) { $n = () = $1 =~ /<ul class="tabs"/g; $h = () = $1 =~ /<h2/g; print "$n $h" }')" "1 0"
  like "spoken: each row's repo, in small type" "$dump" '*<div class="tab-repo">Bird-log</div><div class="tab-name">Sightings</div>*'
  check "spoken: a row's repo, name, state, count and context past the first mark" "$(srow supa-fx-a1)" "garden-app Planner Idle · 2 in background · 260k"
  like "spoken: that context marked" "$dump" '*<span class="tab-context" data-mark="1">260k</span>*'
  check "spoken: a busy row with no count above zero" "$(srow supa-fx-a3)" "garden-app Raised beds Working"
  check "spoken: a row with no context" "$(srow supa-fx-b1)" "Bird-log Sightings Idle"
  like "spoken: at 1920x1080, the main area at least 75% of the window" "$(attr '<main id="page"' data-main-share)" '0.7[5-9]<->|0.[89]<->|1.000'
  check "spoken: the sidebar fits without scrolling" "$(attr '<nav id="sidebar"' data-fits)" 1
  check "spoken: no blank line for a tab with a row" "$(attr '<main id="page"' data-norow)" ""
  check "spoken: each row carries its tab" "$(print -r -- $dump | grep -o 'data-session="supa-fx-b1" data-tab="FX-B1"')" \
    'data-session="supa-fx-b1" data-tab="FX-B1"'
  # A click on a row (specs/mac-visual-mobile.md, fixtures/row-click.mjs): the page's own POST /focus
  # reaches the stand-in listener started above as the row's line.
  if command -v node > /dev/null; then
    rm -f $T/focus.got
    click_out=$(node $mac/test/fixtures/row-click.mjs $chrome $(mktemp -d $T/chrome.XXXXXX) $port supa-fx-a2 FX-B1 2>&1)
    check "a live page's row: a pointer, then the click" "$(print -r -- $click_out | tr '\n' ' ')" "row: pointer clicked: FX-B1 "
    check "the click reached the listener as its line" "$(cat $T/focus.got 2>/dev/null; print x)" $'{"tab":"FX-B1"}\nx'
    # The page as an installed app (specs/mac-visual-mobile.md, step 9; fixtures/app-manifest.mjs):
    # Chrome finds the linked manifest with no parse errors and its own install checks pass.
    app_out=$(node $mac/test/fixtures/app-manifest.mjs $chrome $(mktemp -d $T/chrome.XXXXXX) $port 2>&1)
    check "a live page: its manifest, and Chrome's install checks" "$(print -r -- $app_out | tr '\n' ' ')" \
      "manifest: /manifest.webmanifest 0 installable: yes "
    # The phone layout (specs/mac-visual-mobile.md, decisions 13 and 15; fixtures/phone-view.mjs) at
    # 412x915 (a mobile device metrics override; --window-size alone gave 500x828), with a summary whose
    # diagram and table are wider than the phone, on the spoken page.
    fixture supa-fx-a2 "Phone summary" $'## Flow\n\n```mermaid\nflowchart LR\n  A["Take one"] --> B["Whisper here"] --> C["Claude Code"] --> D["Stop hook"] --> E["Summary call"] --> F["Speech queue"] --> G["ElevenLabs"] --> H["Shokz"]\n```\n\n| Engine | Latency | Credits | Fallback | Streaming | Voice | Notes |\n|---|---|---|---|---|---|---|\n| ElevenLabsTurboFour | 300ms | Half-of-v4 | KokoroLocal | Websocket | Bradford | Default-on-this-Mac |'
    # And a reply opening with a table as wide, then plain text past the screen.
    reply_fixture supa-fx-a2 "| Engine | Latency | Credits | Fallback | Streaming | Voice | Notes |
|---|---|---|---|---|---|---|
| ElevenLabsTurboFour | 300ms | Half-of-v4 | KokoroLocal | Websocket | Bradford | Default-on-this-Mac |

$(for i in {1..40}; do print -r -- "Line $i of the reply, plain text that wraps on a phone."; print; done)"
    phone_out=$(node $mac/test/fixtures/phone-view.mjs $chrome $(mktemp -d $T/chrome.XXXXXX) $port supa-fx-a2 $R/visual/page 2>&1)
    phone_step() { check "phone layout, $1" "$(print -r -- $phone_out | sed -n "s/^$1: //p")" "$2" }
    # The views' order: sidebar, summary, spoken, reply (Curtis, 2026-11-17, 20:42).
    phone_step layout "412x915 | phone | x mandatory | sidebar=100 visual=100 spoken=100 reply=100"
    phone_step home sidebar
    phone_step "swipe 1" summary
    phone_step "swipe 2" spoken
    phone_step "the window page after the swipes" unchanged
    phone_step "a page change" "summary spoken unmoved"
    phone_step "D-pad steps" "reply sidebar reply"
    phone_step diagram "auto wider than its box css size"
    phone_step "wide table" "auto wider than the summary reachable hidden"   # its own box scrolls, not the summary
    phone_step "in the background, then back" "hidden reply"   # back to the view the steps left
    phone_step "landscape, then upright" "desk hidden none | a view sent"
    phone_step "reply table" "auto wider than the reply hidden"   # its own box scrolls, not the reply
    phone_step "a swipe on the reply" "reply spoken"
    phone_step "spoken size" "fits larger than the reply a short one larger fits"   # Curtis, 2026-11-17, 20:41
    print -r -- "  ($(print -r -- $phone_out | grep '^spoken px'))"
    rm -f $R/visual/supa-fx-a2.json
  else
    print "  (no node: the live row click, the install checks and the phone layout skipped)"
  fi
  print -r -- '{"type":"assistant","message":{"model":"m","usage":{"input_tokens":460000}},"isSidechain":false}' >> $PROJ/$FX_PLANNER.jsonl
  check "a context past the second mark" "$(await_status '[.sidebar[] | select(.tab == "FX-A1") | .context][0]' 460000)" 460000
  for p in summary reply; do
    check "POST /page $p" "$(post_page $p)" "$p 200"
    PAGE_SIZE=1920,1080 page supa-fx-a2; done_in "the sidebar on the $p page"
    check "$p: the sidebar shown, the view's tab highlighted" "$(attr '<nav id="sidebar"' data-shown) $(srows)" \
      "1 supa-fx-a2* supa-fx-a1 supa-fx-b1 supa-fx-a3 "
    like "$p: the main area at least 75%" "$(attr '<main id="page"' data-main-share)" '0.7[5-9]<->|0.[89]<->|1.000'
  done
  like "the context past the second mark, marked strongly" "$dump" '*<span class="tab-context" data-mark="2">460k</span>*'
  check "POST /page status" "$(post_page status)" "status 200"
  PAGE_SIZE=1920,1080 page supa-fx-a2; done_in "the status page, no sidebar"
  check "status: no sidebar, the page full width" "$(attr '<nav id="sidebar"' data-shown) $(attr '<main id="page"' data-main-share)" "0 1.000"
  check "POST /page spoken" "$(post_page spoken)" "spoken 200"
  print -r -- FX-B1 > $T/front
  page ''; done_in "the tab in front, FX-B1"
  check "the tab in front's row highlighted" "$(srows)" "supa-fx-a2 supa-fx-a1 supa-fx-b1* supa-fx-a3 "
  print -r -- FX-A3 > $T/front
  page ''; done_in "the tab in front, FX-A3"
  check "another tab in front: the highlight moves with it" "$(srows)" "supa-fx-a2 supa-fx-a1 supa-fx-b1 supa-fx-a3* "
  like "and the main area shows that tab's page" "$dump" '*<h1 id="spoken-tab">Raised beds</h1>*'
  print -r -- TAB3 > $T/front
  page ''; done_in "a tab with no row in front"
  check "a tab with no row: no row highlighted" "$(srows)" "supa-fx-a2 supa-fx-a1 supa-fx-b1 supa-fx-a3 "
  check "a tab with no row: the one line" "$(attr '<main id="page"' data-norow) $(print -r -- $dump | grep -o '<p id="norow-text">[^<]*</p>')" \
    '1 <p id="norow-text">Not a Claude Code tab</p>'
  print -r -- FX-A2 > $T/front
  print -r -- '["FX-A3","GONE-1","FX-B1"]' > $R/recent-tabs.json
  check "the D-pad's order for the page" "$(await_status $SIDEBAR_ORDER 'FX-A3 FX-B1 FX-A2 FX-A1')" 'FX-A3 FX-B1 FX-A2 FX-A1'
  PAGE_SIZE=1920,1080 page ''; done_in "the sidebar in the D-pad's order"
  check "the rows in run/recent-tabs.json's order, then Supacode's; the highlight still the view's tab" \
    "$(srows)" "supa-fx-a3 supa-fx-b1 supa-fx-a2* supa-fx-a1 "
  rm -f $R/recent-tabs.json
  # The summary-waiting dot (AO-11): on a plain row and on the highlighted one, supa-fx-a2, which still
  # has the spoken page's waiting summaries. VA_VISUAL_SHOT=<file.png> also saves a 1920x1080
  # screenshot of it, light, and dark beside it as <file>-dark.png, for a look by eye.
  mkdir -p $R/waiting/supa-fx-a1 && print -r -- "Made-up summary." > $R/waiting/supa-fx-a1/1.txt
  check "each row's summary_waiting" \
    "$(await_status '[.sidebar[] | "\(.tab)=\(.summary_waiting)"] | join(" ")' 'FX-A2=true FX-A1=true FX-B1=false FX-A3=false')" \
    'FX-A2=true FX-A1=true FX-B1=false FX-A3=false'
  PAGE_SIZE=1920,1080 page supa-fx-a2; done_in "the summary-waiting dots"
  # dots: the rows with a dot before their name, each its session, with * for the highlighted one.
  dots() { print -r -- $dump | perl -ne 'while (/<li class="tab" data-session="([^"]*)"(?: data-tab="[^"]*")?( data-front="1")?>(?:(?!<\/li>).)*?<div class="tab-name"><span class="tab-dot"/g) { print $1, ($2 ? "*" : ""), " " }' }
  check "the dot on the waiting rows only, the highlighted one included" "$(dots)" "supa-fx-a2* supa-fx-a1 "
  like "the dot labelled, the name after it" "$dump" \
    '*<div class="tab-name"><span class="tab-dot" role="img" aria-label="summary waiting" title="summary waiting"></span>Planner</div>*'
  like "a row with none: the name alone" "$dump" '*<div class="tab-name">Sightings</div>*'
  if [[ -n $VA_VISUAL_SHOT ]]; then
    for scheme in light dark; do
      out=$VA_VISUAL_SHOT; [[ $scheme == dark ]] && out=${VA_VISUAL_SHOT%.png}-dark.png
      rm -f $out
      perl -e 'alarm 30; exec @ARGV' $chrome --headless --disable-gpu --user-data-dir=$(mktemp -d $T/chrome.XXXXXX) \
        --window-size=1920,1080 --blink-settings=preferredColorScheme=$([[ $scheme == dark ]] && print 0 || print 1) \
        --virtual-time-budget=5000 \
        --screenshot=$out "http://127.0.0.1:$port/?session=supa-fx-a2&once=1" > /dev/null 2>&1
      check "a $scheme screenshot saved" "$(there $out)" there
    done
  fi
  rm -rf $R/waiting/supa-fx-a1
  rm -f $R/tab-activity.json
  head -n 9 $mac/visual/fixtures/transcript-context.jsonl > $PROJ/$FX_PLANNER.jsonl
  rm -rf $R/waiting/supa-fx-a2 $R/tmp/supa-fx-a2 $R/visual/supa-fx-a2.reply.json $R/visual/page $R/playing.json
else
  print "  page case skipped: vendor files missing"
fi

print "stop"
check "stop" "$(/bin/zsh -f $M/bin/va-visual-server stop)" stopped
check "SIGTERM removed the port file" "$(there $R/visual/server.port)" none
check "status" "$(/bin/zsh -f $M/bin/va-visual-server status)" stopped

# The Stop hook, as Claude Code runs it for a voice tab in front.
HOOK_REPLY=$'Two ways:\n\n1. Keep the pane\n2. Use a window\n\nWhich one?'
HOOK_MD=$'## Two ways\n\n1. Keep the pane\n2. Use a window'
# stop_hook <session> <last message> <transcript>: the hook in the foreground, its output and error in
# hook-<session>.out. Sets exit_s, when its own process ended, from its start; holders, the copy's
# processes (the visual job's among them) that still hold that output then (it isn't read to its end
# here: the summary call's watchdog leaves a bare sleep holding it for up to 20 s); and start, the
# hook's START (its waiting summary is named by it, and the stub va-speak leaves it there).
stop_hook() {
  local t0=$EPOCHREALTIME w out=$T/hook-$1.out
  mkdir -p $R/voice && : > $R/voice/$1
  jq -nc --arg m "$2" --arg cwd $CWD --arg t "$3" \
    '{hook_event_name: "Stop", cwd: $cwd, last_assistant_message: $m, transcript_path: $t}' |
    ZMX_SESSION=$1 /bin/zsh -f $M/hooks/stop.sh > $out 2>&1
  exit_s=$(( EPOCHREALTIME - t0 ))
  holders=$(lsof -t $out 2>/dev/null | xargs ps -o command= -p 2>/dev/null | grep -F -- "$T/")
  w=($R/waiting/$1/*.txt(N))
  start=${${w[-1]:t}:r}
}
stop_lines() { jq -s --arg s $1 'map(select(.event == "Stop" and .session == $s)) | length' $R/hooks.log 2>/dev/null }
visual_line() { jq -c --arg s $1 'select(.event == "Visual" and .session == $s)' $R/hooks.log 2>/dev/null | tail -1 }
has_visual_line() { [[ -n $(visual_line $1) ]] }
wait_for() {  # wait_for <seconds> <command...>
  local until=$((EPOCHREALTIME + $1)); shift
  until "$@"; do (( EPOCHREALTIME < until )) || return 1; sleep 0.05; done
}
secs() { printf '%.2f' $1 }

print "the Stop hook without the server: no visual call, file or Visual line"
print -r -- H0 > $T/front
answer $HOOK_MD
rm -f $T/visual.in $T/summary.in
stop_hook supa-h0 $HOOK_REPLY $T/custom.jsonl
exit_none=$exit_s
sleep 0.5   # the visual job runs detached: time for it to do what it would
check "the hook ran: its summary call, its Stop line and its speech" \
  "$(there $T/summary.in) $(stop_lines supa-h0) $(grep -c '^summary|Fixed summary.$' $T/spoken.txt)" "there 1 1"
check "no visual call" "$(there $T/visual.in)" none
check "no visual file" "$(there $R/visual/supa-h0.json)" none
check "no Visual line" "$(visual_line supa-h0)" ""

print "the Stop hook with the server: the tab's visual file and a Visual line with the hook's start"
check "start" "$(HOME=$T/home /bin/zsh -f $M/bin/va-visual-server start 2>&1)" started
print -r -- H1 > $T/front
rm -f $T/visual.in $T/summary.in
stop_hook supa-h1 $HOOK_REPLY $T/custom.jsonl
exit_fast=$exit_s
wait_for 3 has_visual_line supa-h1
like "the hook's start" "$start" "<->.<->"
check "the visual call: the turn's last reply" "$(<$T/visual.in)" "$HOOK_REPLY"
check "the file: written, with the session's title" "$(jq -r '"\(.result) [\(.title)]"' $R/visual/supa-h1.json)" "written [Visual tests]"
check "the file: the call's markdown" "$(jq -r .markdown $R/visual/supa-h1.json)" "$HOOK_MD"
check "the file: the hook's start" "$(jq --argjson s ${start:-0} '.start == $s' $R/visual/supa-h1.json)" true
check "the Visual line: the hook's start" "$(visual_line supa-h1 | jq -r '"\(.start) \(.result)"')" "$start written"
check "the summary as before: one Stop line, spoken" \
  "$(stop_lines supa-h1) $(jq -r --arg s supa-h1 'select(.event == "Stop" and .session == $s) | .say' $R/hooks.log)" "1 Fixed summary."

print "a notice's turn: no visual call"
NOTICE_REPLY='Noted: the worker has exited.'
jq -nc '{type: "user", isMeta: true, message: {role: "user", content: "[Cross-session idle notice] \"worker\", which you asked to be notified about, has exited (at 14:17) before going idle."}}' > $T/notice.jsonl
jq -nc --arg t $NOTICE_REPLY '{type: "assistant", message: {role: "assistant", content: [{type: "text", text: $t}]}}' >> $T/notice.jsonl
print -r -- H2 > $T/front
rm -f $T/visual.in
stop_hook supa-h2 $NOTICE_REPLY $T/notice.jsonl
sleep 0.5
check "the hook found a notice's turn" "$(jq -r --arg s supa-h2 'select(.event == "Stop" and .session == $s) | .turn' $R/hooks.log)" notice
check "no visual call" "$(there $T/visual.in)" none
check "no visual file" "$(there $R/visual/supa-h2.json)" none
check "no Visual line" "$(visual_line supa-h2)" ""

print "a visual call that takes 10 s: the hook doesn't wait for it"
print -r -- H4 > $T/front
answer $HOOK_MD slow
rm -f $T/visual.in
stop_hook supa-h4 $HOOK_REPLY $T/custom.jsonl
print "  (the hook's own process ended after $(secs $exit_none) s without the server, $(secs $exit_fast) s with the call answering at once, $(secs $exit_s) s with it taking 10 s)"
check "the hook exited within 1 s of when it does with the call answering at once" $(( exit_s - exit_fast < 1 )) 1
check "and within 1 s of when it does without the server" $(( exit_s - exit_none < 1 )) 1
check "its Stop line written by then" "$(stop_lines supa-h4)" 1
check "the visual call still running then" "$(there $T/visual.in) $(there $R/visual/supa-h4.json)" "there none"
check "and nothing of the copy's, the visual job included, holds the hook's output or error" "$holders" ""
has_reply() { [[ -r $R/visual/supa-h4.reply.json ]] }
wait_for 2 has_reply
check "the reply file, written before the slow call returns, with the turn's reply and the hook's start" \
  "$(jq -r .markdown $R/visual/supa-h4.reply.json 2>/dev/null)|$(jq --argjson s ${start:-0} '.start == $s' $R/visual/supa-h4.reply.json 2>/dev/null)|$(there $R/visual/supa-h4.json)" \
  "$HOOK_REPLY|true|none"
wait_for 12 has_visual_line supa-h4
check "it finished after the hook: its file and Visual line, with the hook's start" \
  "$(jq -r .markdown $R/visual/supa-h4.json 2>/dev/null)|$(visual_line supa-h4 | jq -r '"\(.start) \(.result)"')" "$HOOK_MD|$start written"

# copilot_stop <session>: a Copilot agentStop for that voice tab, as the hook runs it (it detaches
# itself), on the fixture's event log, copied into a session folder with a workspace.yaml naming it.
# Sets start0, when it was run.
COPILOT_REPLY=$(jq -Rrn -f $mac/hooks/copilot-reply.jq < $mac/test/fixtures/copilot/events.jsonl)
mkdir -p $T/copilot-run/c-turn
cp $mac/test/fixtures/copilot/events.jsonl $T/copilot-run/c-turn/events.jsonl
print -rl -- 'id: c-turn' "cwd: $CWD" 'name: "Copilot \"visual\" tests"' > $T/copilot-run/c-turn/workspace.yaml
copilot_stop() {
  mkdir -p $R/voice && : > $R/voice/$1
  start0=$EPOCHREALTIME
  jq -c --arg cwd $CWD --arg t $T/copilot-run/c-turn/events.jsonl '.cwd = $cwd | .transcriptPath = $t' \
    $mac/test/fixtures/copilot/agentStop.json | ZMX_SESSION=$1 /bin/zsh -f $M/hooks/stop.sh agentStop > /dev/null 2>&1
}
copilot_stopped() { jq -e --arg s $1 'select(.event == "agentStop" and .session == $s and has("summary_s"))' $R/hooks.log > /dev/null 2>&1 }
print -r -- $'VA_AGENT=copilot\nVA_SUMMARY_MODEL=\nVA_SUMMARY_EFFORT=' > $M/config.local.sh

print "Copilot: a turn's reply and visual summary pages (step 7)"
print -r -- H3 > $T/front
rm -f $T/copilot-visual.*(N) $T/copilot.ran $T/visual.in
answer $HOOK_MD
copilot_stop supa-h3
wait_for 10 copilot_stopped supa-h3
wait_for 5 has_visual_line supa-h3
check "the detached hook ran: its Copilot summary call and its line" "$(there $T/copilot.ran) $(copilot_stopped supa-h3 && print logged)" "there logged"
check "the visual call through copilot, not claude" "$(there $T/copilot-visual.in) $(there $T/visual.in)" "there none"
prompt=$(<$T/copilot-visual.in)
check "its prompt: prompts/visual.md, then the reply between reply tags" \
  "$([[ $prompt == "$(<$M/prompts/visual.md)"* && $prompt == *"<reply>"$'\n'"$COPILOT_REPLY"$'\n'"</reply>" ]] && print yes)" yes
check "its flags: no tools, no ask_user, no custom instructions, no model or effort when unset" "$(<$T/copilot-visual.args)" \
  "-s --no-color --no-ask-user --no-custom-instructions '--available-tools=__none__'"
check "the call: with VA_SUMMARY" "$(<$T/copilot-visual.env)" 1
check "the reply file: the reply, with the workspace.yaml name as its title" \
  "$(jq -r '"\(.title)|\(.markdown)"' $R/visual/supa-h3.reply.json 2>/dev/null)" "Copilot \"visual\" tests|$COPILOT_REPLY"
check "the visual file: written, with the call's markdown and the same title" \
  "$(jq -r '"\(.result)|\(.title)|\(.markdown)"' $R/visual/supa-h3.json 2>/dev/null)" "written|Copilot \"visual\" tests|$HOOK_MD"
check "the Visual line: written" "$(visual_line supa-h3 | jq -r .result)" written

print "Copilot: a visual call that takes 10 s doesn't delay the spoken summary"
print -r -- H5 > $T/front
rm -f $T/copilot-visual.*(N)
answer $HOOK_MD slow
spoken0=$(grep -c . $T/spoken.txt 2>/dev/null)
spoke() { (( $(grep -c . $T/spoken.txt 2>/dev/null) > spoken0 )) }
copilot_stop supa-h5
wait_for 10 copilot_stopped supa-h5
wait_for 5 spoke
spoken_s=$(( EPOCHREALTIME - start0 ))
check "the agentStop line and the spoken summary came while the visual call still runs" \
  "$(copilot_stopped supa-h5 && print logged) $(spoke && print spoken) $(there $T/copilot-visual.in) $(there $R/visual/supa-h5.json)" \
  "logged spoken there none"
check "both within 5 s of the hook" "$(( spoken_s < 5 ))" 1
wait_for 14 has_visual_line supa-h5
check "then the visual file, after the call's 10 s" "$(jq -r .result $R/visual/supa-h5.json 2>/dev/null) $(( EPOCHREALTIME - start0 >= 10 ))" "written 1"
rm -f $M/config.local.sh

print "Copilot mode: the server's agent and marks from config.local.sh, Copilot's sessions and rows"
/bin/zsh -f $M/bin/va-visual-server stop > /dev/null
print -r -- $'VA_AGENT=copilot\nVA_CONTEXT_WARN=(100000 300000)' > $M/config.local.sh
# Made-up Copilot sessions under the test's VA_COPILOT_STATE: copilot pid 900001 in tab supa-fx-a1
# (its zmx pid in the stub zmx list), with a workspace name, an event log whose text holds the
# marker, and the hooks' status file busy; a live lock with no tab (900777); and the stale status
# file written before the Claude Code server started (900002, a process ps doesn't list). ps is
# stubbed for this server only, so these pids count as running.
CS=$T/copilot-state
mkdir -p $CS/c-one $CS/c-hook $T/stubs-ps
: > $CS/c-one/inuse.900001.lock
: > $CS/c-hook/inuse.900777.lock
print -rl -- 'id: c-one' 'cwd: /Users/alex/dev/garden-app' 'name: Copilot one' "summary: PRIVATE-MARKER-copilot" > $CS/c-one/workspace.yaml
print -rl -- 'id: c-hook' 'cwd: /tmp' 'name: Hook call' > $CS/c-hook/workspace.yaml
jq -nc '{type: "session.usage_record", data: {usage: {interactionType: "conversation-agent", inputTokens: 230000, outputTokens: 1000, maxPromptTokens: 272000}}}' > $CS/c-one/events.jsonl
jq -nc '{type: "assistant.message", data: {content: "PRIVATE-MARKER-copilot said this"}}' >> $CS/c-one/events.jsonl
jq -nc '{type: "session.usage_record", data: {usage: {interactionType: "conversation-subagent", inputTokens: 5, outputTokens: 5, maxPromptTokens: 128000}}}' >> $CS/c-one/events.jsonl
print -r -- '{"pid": 900001, "sessionId": "c-one", "cwd": "/Users/alex/dev/garden-app", "status": "busy"}' > $R/copilot-sessions/900001.json
stub $T/stubs-ps/ps 'print -rl -- "900001 1" "900777 1" "1 0"'
check "start" "$(HOME=$T/home PATH=$T/stubs-ps:$PATH /bin/zsh -f $M/bin/va-visual-server start 2>&1)" started
port=$(<$R/visual/server.port)
check "Copilot's agent and the local marks" \
  "$(curl -s -m 5 http://127.0.0.1:$port/status | jq -c '[.agent, .context_marks]')" '["copilot",[100000,300000]]'
check "the status page lists Copilot's session in its tab, none without one, no stale one" \
  "$(await_status '[.agents_ok, ([.groups[].sessions[] | "\(.name)=\(.tab)=\(.status)=\(.kind)"] | join(" "))] | map(tostring) | join("|")' 'true|Copilot one=supa-fx-a1=busy=interactive')" \
  'true|Copilot one=supa-fx-a1=busy=interactive'
check "the sidebar: Copilot's row only, with its context against its window" \
  "$(curl -s -m 5 http://127.0.0.1:$port/status | jq -r '[.sidebar[] | "\(.repo)/\(.tab)=\(.name)=\(.status)=\(.context)/\(.context_window)"] | join(" ")')" \
  "garden-app/FX-A1=Copilot one=busy=231000/272000"
check "no marker in the status" "$(curl -s -m 5 http://127.0.0.1:$port/status | grep -c PRIVATE-MARKER)" 0
check "no marker or copilot line in the server's log" "$(grep -c 'PRIVATE-MARKER\| copilot: \| context: ' $R/visual-server.log)" 0
if [[ -n ${chrome-} ]]; then
  print -r -- FX-A1 > $T/front
  check "POST /page spoken" "$(post_page spoken)" "spoken 200"
  PAGE_SIZE=1920,1080 page ''; done_in "the Copilot tab in front"
  check "Copilot mode: its row highlighted" "$(srows)" "supa-fx-a1* "
  check "Copilot mode: the row's context against its window, marked past 80%" "$(srow supa-fx-a1)" "garden-app Copilot one Working · 231k of 272k"
  like "Copilot mode: that context marked" "$dump" '*<span class="tab-context" data-mark="1">231k of 272k</span>*'
  print -r -- FX-A2 > $T/front
  page ''; done_in "a Claude Code tab in front, in Copilot mode"
  check "Copilot mode: a tab not running Copilot shows the one line" \
    "$(attr '<main id="page"' data-norow) $(print -r -- $dump | grep -o '<p id="norow-text">[^<]*</p>')" '1 <p id="norow-text">Not a Copilot tab</p>'
  rm -f $R/visual/page
fi
rm -f $M/config.local.sh $R/copilot-sessions/900001.json

print "the end"
check "stop" "$(/bin/zsh -f $M/bin/va-visual-server stop)" stopped
check "supacode was asked nothing but the tab in front and the list commands" "$(there $T/supacode.other)" none
check "nothing played" "$(there $T/played)" none

print
print "$pass passed, $fail failed"
(( fail == 0 ))
