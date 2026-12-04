#!/bin/zsh -f
# va-new.sh: what bin/va-new hands Supacode, on a copy of mac/ in a temporary folder with its own
# run/, a stub supacode that records each `tab new`'s arguments, a stub uuidgen (one fixed tab ID)
# and a stub coo. With no arguments (Y's path) the arguments must be exactly what they were before
# --worktree, --prompt-file and --title (specs/archive/save-to-repo.md, step 2). The typed input is run in
# zsh, so the stub coo shows the first prompt it would get: with --prompt-file, a line naming the file. The live mac/run/ and Supacode are
# never touched. About 1 s. Prints each check; exits 1 if any failed.
emulate zsh
setopt extendedglob

mac=${0:A:h:h}
T=$(mktemp -d ${TMPDIR:-/tmp}/va-new.XXXXXX) || exit 1
T=${T:A}
trap 'rm -rf $T' EXIT
M=$T/repo/mac R=$T/repo/mac/run
mkdir -p $M $T/stubs
cp -R $mac/config.sh $mac/bin $M/
unset VA_RUN VA_CLAUDE_ARGS VA_AGENT_ARGS VA_AGENT VA_COORDINATOR

where=$(/bin/zsh -fc "source $M/config.sh; print -r -- \$VA_MAC \$VA_RUN")
[[ $where == "$M $R" ]] || { print "the copy's config points elsewhere: $where"; exit 1 }

# The stub supacode: `worktree list --focused` prints $T/focused (empty: none focused); `tab new`
# writes its arguments, one per line, quoted, to $T/args, and exits with $T/tab-exit (0 if none).
print -r -- "#!/bin/zsh -f
case \$1 in
  worktree) [[ -f $T/focused ]] && cat $T/focused ;;
  tab) for a in \"\$@\"; do print -r -- \"\${(q+)a}\"; done > $T/args
       exit \$(cat $T/tab-exit 2>/dev/null || print 0) ;;
esac" > $T/stubs/supacode
print -r -- '#!/bin/zsh -f
print 0A1B2C3D-0000-4000-8000-00000000CAFE' > $T/stubs/uuidgen
# The copy's va-tabs, a stub: records its arguments in $T/tabs.ran and prints $T/tabs.json, the open
# tabs a talk tab's name is bumped past (nothing when there is none).
print -r -- "#!/bin/zsh -f
print -r -- \"\$*\" >> $T/tabs.ran; [[ -f $T/tabs.json ]] && cat $T/tabs.json; exit 0" > $M/bin/va-tabs
chmod +x $M/bin/va-tabs
print -r -- "#!/bin/zsh -f
print -rn -- \"\$1\" > $T/coo.prompt; print -r -- \$# > $T/coo.count" > $T/stubs/coo
chmod +x $T/stubs/*
export PATH=$T/stubs:$PATH LANG=en_US.UTF-8
TAB=0A1B2C3D-0000-4000-8000-00000000CAFE SESSION=supa-0a1b2c3d-0000-4000-8000-00000000cafe

# Two worktree folders, the second with a space; their IDs are the paths, percent-encoded.
encode() { local s=${1//\//%2F}; print -r -- ${s// /%20} }
W1=$T/dev/front-repo W2="$T/dev/other repo"
mkdir -p $W1 $W2
ID1=$(encode $W1) ID2=$(encode $W2)

pass=0 fail=0
check() {  # check <what> <value> <expected>
  if [[ $2 == "$3" ]]; then print -r -- "  ok   $1"; (( pass += 1 ))
  else print -r -- "  FAIL $1: got '$2', expected '$3'"; (( fail += 1 )); fi
}
quoted() { local a; for a in "$@"; do print -r -- "${(q+)a}"; done }
run() {  # run <args...>: va-new on the copy, after clearing the stub's record and the marks
  rm -f $T/args $T/out $T/err $T/coo.prompt $T/coo.count $T/tabs.ran $R/voice/*(N)
  zsh -f $M/bin/va-new "$@" > $T/out 2> $T/err
}
args() { cat $T/args 2>/dev/null }
typed() {  # the --input the stub got, run as the tab's shell would, with the stub coo
  local input=${(Q)${(f)"$(args)"}[-1]}
  rm -f $T/coo.prompt; zsh -fc $input
}

print "no arguments, a focused worktree (Y's path)"
print -r -- $ID1 > $T/focused
run; check "exit" $? 0
# Exactly as va-new passed them before the arguments existed (va-new at 395dac2), with the launcher
# coo, VA_COORDINATOR's default, where coord was until VA-64.
check "the arguments as before" "$(args)" "$(quoted tab new --worktree $ID1 --id $TAB --input "cd ${(qq)W1} && coo ")"
check "an empty voice mark" "$(wc -c < $R/voice/$SESSION | tr -d ' ')" 0
check "prints the worktree and tab" "$(<$T/out)" "$ID1 $TAB"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f2-)" "va-new $SESSION worktree=$ID1 tab=$TAB folder=$W1"
check "the open tabs aren't read" "$(cat $T/tabs.ran 2>/dev/null)" ""

print "no arguments, none focused: the worktree of the session that last spoke"
rm -f $T/focused
print -r -- "{\"worktree\": \"$ID2\"}" > $R/last.json
run; check "exit" $? 0
check "the arguments as before" "$(args)" "$(quoted tab new --worktree $ID2 --id $TAB --input "cd ${(qq)W2} && coo ")"
rm -f $R/last.json

print "no arguments, no worktree at all"
run; check "exit" $? 2
check "no tab" "$(args)" ""

# The bridge's prompt: several lines, quotes, a dollar sign and a backtick. coo gets only a line naming
# the file, never its text, so no command line holds the prompt (VA-84); a quote in the path stays text.
prompt=$'Write this up as a draft spec.\n\nCurtis: what about "the repo picker" and $HOME `date`?\nAssistant: It\'s doable.'
P="$T/Curtis's save dir/20261115-141500-other repo.md"
mkdir -p ${P:h}; print -r -- $prompt > $P
first="Read $P and follow it as your first prompt."

print -r -- "--worktree, --prompt-file and --title, with spaces in the folder and the file's path"
print -r -- $ID1 > $T/focused   # ignored: --worktree wins
run --worktree $ID2 --prompt-file $P --title "Repo picker"; check "exit" $? 0
check "the arguments: in the background, with a timeout and the title" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB --background --timeout 6 "--title=Repo picker" \
     --input "cd ${(qq)W2} && coo  ${(qq)first}")"
check "the mark holds the first prompt" "$(<$R/voice/$SESSION)" "$first"
check "prints the worktree and tab" "$(<$T/out)" "$ID2 $TAB"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f2-)" "va-new $SESSION worktree=$ID2 tab=$TAB folder=$W2"
typed
check "the typed input gives coo the prompt as one argument" "$(<$T/coo.count)" 1
check "the typed input gives coo the line naming the file" "$(<$T/coo.prompt)" "$first"

print -r -- "--worktree alone"
run --worktree $ID1; check "exit" $? 0
check "the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB --background --timeout 6 --input "cd ${(qq)W1} && coo ")"
check "an empty voice mark" "$(wc -c < $R/voice/$SESSION | tr -d ' ')" 0

print -r -- "a title starting with a dash is one argument, --title=<title>"
run --worktree $ID1 --title "-x: the dash topic"; check "exit" $? 0
check "the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB --background --timeout 6 "--title=-x: the dash topic" --input "cd ${(qq)W1} && coo ")"

print "a relative prompt-file path is made absolute"
(cd ${P:h} && zsh -f $M/bin/va-new --worktree $ID1 --prompt-file ${P:t} > $T/out 2> $T/err); check "exit" $? 0
typed
check "coo gets the line naming the absolute path" "$(<$T/coo.prompt)" "$first"

print "refusals"
run --worktree $ID1 --prompt-file $T/missing.md; check "a missing prompt file: exit" $? 2
check "no tab" "$(args)" ""
run --title; check "an argument with no value: exit" $? 2
for flag in --title --worktree --prompt-file; do
  run --worktree $ID1 $flag ""; check "an empty $flag: exit" $? 2
  check "an empty $flag: says why" "$(<$T/err)" "va-new: $flag needs a value"
  check "an empty $flag: no tab" "$(args)" ""
done
run --nope x; check "an unknown argument: exit" $? 2
check "no tab" "$(args)" ""
run --worktree "%2Fnowhere%2F"; check "a worktree with no folder: exit" $? 2
print 1 > $T/tab-exit
run --worktree $ID1 --prompt-file $P; check "tab new fails: exit" $? 2
check "the mark is removed" "$(print $R/voice/*(N))" ""
rm -f $T/tab-exit

print -r -- "--prompt-file with Copilot (specs/archive/copilot-voice-parity.md, decision 11): -i and the line"
print -r -- "VA_AGENT=copilot" > $M/config.local.sh
run --worktree $ID2 --prompt-file $P --title "Repo picker"; check "exit" $? 0
check "the arguments: --no-ask-user, then -i and the quoted line naming the file" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB --background --timeout 6 "--title=Repo picker" \
     --input "cd ${(qq)W2} && coo --no-ask-user  -i ${(qq)first}")"
check "... never the file's text" "$(grep -cF 'the repo picker' $T/args)" 0
check "the mark holds the line" "$(<$R/voice/$SESSION)" "$first"
typed
check "the typed input gives coo -i and the line as two arguments" "$(<$T/coo.count) $(<$T/coo.prompt)" "3 --no-ask-user"
print -r -- "#!/bin/zsh -f
print -r -- \$# > $T/coo.count; print -rn -- \"\${@[-1]}\" > $T/coo.prompt; print -r -- \"\${@[-2]}\" > $T/coo.flag" > $T/stubs/coo
typed
check "... the last two being -i and the line" "$(<$T/coo.flag) $(<$T/coo.prompt)" "-i $first"
print -r -- "#!/bin/zsh -f
print -rn -- \"\$1\" > $T/coo.prompt; print -r -- \$# > $T/coo.count" > $T/stubs/coo
run --worktree $ID2 --title "Copilot tab"; check "without a prompt file it opens: exit" $? 0
check "the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB --background --timeout 6 "--title=Copilot tab" \
     --input "cd ${(qq)W2} && coo --no-ask-user ")"
rm -f $M/config.local.sh

print "VA_COORDINATOR in config.local.sh, with Claude"
print -r -- "VA_COORDINATOR=coo-test" > $M/config.local.sh
run --worktree $ID1; check "exit" $? 0
check "the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB --background --timeout 6 --input "cd ${(qq)W1} && coo-test ")"
VA_CLAUDE_ARGS="--model sonnet" run --worktree $ID1; check "with VA_CLAUDE_ARGS: exit" $? 0
check "with VA_CLAUDE_ARGS: the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB --background --timeout 6 --input "cd ${(qq)W1} && coo-test --model sonnet")"
rm -f $M/config.local.sh

print "VA_COORDINATOR in config.local.sh, with Copilot (this Mac's test period)"
print -rl -- "VA_AGENT=copilot" "VA_COORDINATOR=coo-copilot" > $M/config.local.sh
print -r -- $ID1 > $T/focused
run; check "Y's path: exit" $? 0
check "Y's path: the arguments" "$(args)" "$(quoted tab new --worktree $ID1 --id $TAB --input "cd ${(qq)W1} && coo-copilot --no-ask-user ")"
VA_AGENT_ARGS="--model x" run; check "with VA_AGENT_ARGS: exit" $? 0
check "with VA_AGENT_ARGS: the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB --input "cd ${(qq)W1} && coo-copilot --no-ask-user --model x")"
rm -f $M/config.local.sh $T/focused

# Start's "open chat": the tab runs the copy's own bin/va-chat (a stub here, recording where it ran),
# in front, in the worktree Y's tab would open in, with the same empty mark. The real one, where this
# copy has it, is kept as va-chat-real, for its marker's title (below).
[[ -f $M/bin/va-chat ]] && cp $M/bin/va-chat $M/bin/va-chat-real
print -r -- "#!/bin/zsh -f
print -r -- \$PWD \$# \"title=\$VA_CHAT_TITLE\" > $T/chat.ran" > $M/bin/va-chat
chmod +x $M/bin/va-chat
print -r -- "--chat with no Mac chat build"
print -r -- $ID2 > $T/focused
run --chat; check "exit" $? 2
check "says why" "$(<$T/err)" "va-new: no Mac chat build at android/mac-chat/build/install/mac-chat/bin/mac-chat"
check "no tab" "$(args)" ""
mkdir -p $T/repo/android/mac-chat/build/install/mac-chat/bin
# The stub build copies the markers it finds while it runs, as the listener would see them, notes the
# control socket's path it was given, and makes a file there, as the chat binds one
# (specs/desk-chat-mode.md decision 6).
print -r -- "#!/bin/zsh -f
cat $R/chat/*.json > $T/marker.seen 2>/dev/null
print -r -- \"\${VA_CHAT_CONTROL_SOCK-unset}\" > $T/sock.env
[[ -n \${VA_CHAT_CONTROL_SOCK-} ]] && : > \$VA_CHAT_CONTROL_SOCK" > $T/repo/android/mac-chat/build/install/mac-chat/bin/mac-chat
chmod +x $T/repo/android/mac-chat/build/install/mac-chat/bin/mac-chat
print -r -- "--chat, a focused worktree"
print -r -- $ID2 > $T/focused
run --chat; check "exit" $? 0
# Its title (AO-51, specs/chat-enhancements.md step 1): "chat <folder name>", the tab's title and
# VA_CHAT_TITLE before va-chat in the typed input, which writes it into its marker. No -n.
check "the arguments: in front, titled chat <folder>, running va-chat with that title" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB "--title=chat other repo" --input "cd ${(qq)W2} && VA_CHAT_TITLE='chat other repo' ${(qq)M}/bin/va-chat")"
check "an empty voice mark" "$(wc -c < $R/voice/$SESSION | tr -d ' ')" 0
check "prints the worktree and tab" "$(<$T/out)" "$ID2 $TAB"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f2-)" "va-new $SESSION worktree=$ID2 tab=$TAB folder=$W2 chat"
rm -f $T/chat.ran; typed
check "the typed input runs va-chat in the folder, with no arguments and the title" "$(<$T/chat.ran)" "$W2 0 title=chat other repo"
check "the open tabs aren't read by va-tabs" "$(cat $T/tabs.ran 2>/dev/null)" ""
print -r -- "VA_AGENT=copilot" > $M/config.local.sh
run --chat; check "with Copilot the same: exit" $? 0
check "with Copilot the same: the arguments" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB "--title=chat other repo" --input "cd ${(qq)W2} && VA_CHAT_TITLE='chat other repo' ${(qq)M}/bin/va-chat")"
rm -f $M/config.local.sh
# A second chat tab in one repo: past the titles in the live chat markers (a pid that runs, here the
# test's own), never a stale marker's (a pid that has exited), the first free " 2", " 3", ...
chat_titled() {  # chat_titled <what> <title>: the last run titled the tab and passed VA_CHAT_TITLE <title>
  check "$1: the title and VA_CHAT_TITLE" "$(args)" \
    "$(quoted tab new --worktree $ID2 --id $TAB "--title=$2" --input "cd ${(qq)W2} && VA_CHAT_TITLE=${(qq)2} ${(qq)M}/bin/va-chat")"
}
zsh -fc : & wait $!; dead=$!
mkdir -p $R/chat
marker() { print -r -- "{\"pid\": $2, \"zmx\": \"supa-x\", \"started\": 1, \"title\": \"$3\"}" > $R/chat/$1.json }
marker live $$ "chat other repo"
run --chat; chat_titled "a live marker with the title" "chat other repo 2"
marker live2 $$ "chat other repo 2"
run --chat; chat_titled "two live" "chat other repo 3"
rm -f $R/chat/*.json(N)
marker stale $dead "chat other repo"
run --chat; chat_titled "a stale marker's title is free" "chat other repo"
marker live $$ "chat other repo 3"
run --chat; chat_titled "a live marker with another title" "chat other repo"
print -r -- "{\"pid\": $$, \"zmx\": \"supa-x\", \"started\": 1}" > $R/chat/live.json
print -r -- "not json" > $R/chat/bad.json
run --chat; chat_titled "a marker with no title, and one that isn't JSON" "chat other repo"
marker live $$ "chat other repo"
run --chat --title "chat it's mine"; chat_titled "an explicit --title kept as given" "chat it's mine"
rm -f $T/chat.ran; typed
check "an explicit --title: va-chat gets it" "$(<$T/chat.ran)" "$W2 0 title=chat it's mine"
rm -f $R/chat/*.json(N)
# Desk chat mode's double tap with no chat running (specs/desk-chat-mode.md, decision 2): the chat's
# tab opens behind, in the same worktree, so the tab in front stays.
print -r -- "--chat --background"
run --chat --background; check "exit" $? 0
check "the arguments: behind, titled as in front, running va-chat" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB --background "--title=chat other repo" --input "cd ${(qq)W2} && VA_CHAT_TITLE='chat other repo' ${(qq)M}/bin/va-chat")"
check "prints the worktree and the tab" "$(<$T/out)" "$ID2 $TAB"
rm -f $T/chat.ran; typed
check "the typed input runs va-chat as in front" "$(<$T/chat.ran)" "$W2 0 title=chat other repo"
run --background; check "--background alone: exit" $? 2
check "--background alone: no tab" "$(args)" ""
run --talk --background; check "--background with --talk: exit" $? 2
run --chat --background --worktree $ID1; check "--background with --worktree: exit" $? 2
check "--background with --worktree: no tab" "$(args)" ""
# The real va-chat writes the title into its marker, quotes and backslashes escaped, and an empty
# one when run by hand with none. Skipped in a copy of mac/ without the Mac chat (no bin/va-chat).
if [[ -f $M/bin/va-chat-real ]]; then
  markers_seen() {  # markers_seen <title or nothing>: the marker the real va-chat wrote, read as the listener would
    rm -f $T/marker.seen
    if (( $# )); then VA_CHAT_TITLE=$1 ZMX_SESSION=supa-t JAVA_HOME=/x zsh -f $M/bin/va-chat-real < /dev/null
    else ZMX_SESSION=supa-t JAVA_HOME=/x zsh -f $M/bin/va-chat-real < /dev/null; fi
    jq -r '"\(.zmx)|\(.title)"' $T/marker.seen 2>/dev/null
  }
  check "va-chat's marker holds the title" "$(markers_seen "chat other repo")" "supa-t|chat other repo"
  check "va-chat's marker: quotes and a backslash" "$(markers_seen 'chat "a\b"')" 'supa-t|chat "a\b"'
  check "va-chat's marker with none: an empty title" "$(markers_seen)" "supa-t|"
  check "va-chat's marker removed at its exit" "$(print $R/chat/*.json(N))" ""
  # The control socket: its absolute path in the marker's sock, beside the marker as <pid>.sock, and
  # given to the chat as VA_CHAT_CONTROL_SOCK; the file there removed at exit.
  markers_seen "chat other repo" > /dev/null
  sock=$(jq -r .sock $T/marker.seen 2>/dev/null)
  pid=$(jq -r .pid $T/marker.seen 2>/dev/null)
  check "va-chat's marker names the socket beside it" "$sock" "$R/chat/$pid.sock"
  check "the chat is given the same path" "$(<$T/sock.env)" "$sock"
  check "the socket's file removed at its exit" "$(print $R/chat/*.sock(N))" ""
fi
run --chat --prompt-file $P; check "--chat with a prompt file: exit" $? 2
check "--chat with a prompt file: no tab" "$(args)" ""
rm -f $T/focused
run --chat; check "--chat with no worktree: exit" $? 2
check "--chat with no worktree: no tab" "$(args)" ""

# Start's "open a new talk tab" (specs/talk-mode.md, step 9): the tab runs the talk launcher in front,
# with no prompt and the same empty mark. With Claude Code, claude-config's launcher by its path in a
# scratch HOME (with a space, for the quoting), so the typed input never runs the real one, nor a
# `talk` first on the PATH, which stands in for macOS's /usr/bin/talk here. With Copilot, `talk`, the
# alias's name, which the PATH's stub stands in for. Each stub records where it ran and its arguments.
TH="$T/talk home"
mkdir -p $TH/.claude/bin
print -r -- "#!/bin/zsh -f
print -r -- launcher \$PWD \$# \"\$*\" > $T/talk.ran" > $TH/.claude/bin/talk
print -r -- "#!/bin/zsh -f
print -r -- path \$PWD \$# \"\$*\" > $T/talk.ran" > $T/stubs/talk
chmod +x $TH/.claude/bin/talk $T/stubs/talk
print -r -- "--talk, a focused worktree"
print -r -- $ID1 > $T/focused
HOME=$TH run --talk; check "exit" $? 0
# Its name (AO-47): "talk <folder name>", as claude-config's talk names the session, is the tab's
# title and goes to the launcher as -n, first, so the tab and the session show the same name.
check "the arguments: in front, titled talk <folder>, running claude-config's talk by its path with that name" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk front-repo" --input "cd ${(qq)W1} && ${(qq)TH}/.claude/bin/talk -n 'talk front-repo' ")"
check "an empty voice mark" "$(wc -c < $R/voice/$SESSION | tr -d ' ')" 0
check "prints the worktree and tab" "$(<$T/out)" "$ID1 $TAB"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f2-)" "va-new $SESSION worktree=$ID1 tab=$TAB folder=$W1 talk"
rm -f $T/talk.ran; typed
check "the typed input runs that launcher, not a talk on the PATH, in the folder, with only -n and the name" "$(<$T/talk.ran)" "launcher $W1 2 -n talk front-repo"
VA_CLAUDE_ARGS="--model x" HOME=$TH run --talk
check "VA_CLAUDE_ARGS passed on after the name, as to coo" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk front-repo" --input "cd ${(qq)W1} && ${(qq)TH}/.claude/bin/talk -n 'talk front-repo' --model x")"
print -r -- $ID2 > $T/focused
HOME=$TH run --talk; check "a folder with a space: exit" $? 0
check "a folder with a space: the title" "$(grep -c '^'\''--title=talk other repo'\''$' $T/args)" 1
rm -f $T/talk.ran; typed
check "a folder with a space: the name is one argument" "$(<$T/talk.ran)" "launcher $W2 2 -n talk other repo"
print -r -- $ID1 > $T/focused
HOME=$TH run --talk --title "talk it's mine"; check "an explicit --title: exit" $? 0
check "an explicit --title wins, as the title and the name" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk it's mine" --input "cd ${(qq)W1} && ${(qq)TH}/.claude/bin/talk -n ${(qq):-talk it's mine} ")"
rm -f $T/talk.ran; typed
check "an explicit --title: the launcher gets it as the name" "$(<$T/talk.ran)" "launcher $W1 2 -n talk it's mine"
check "an explicit --title: the open tabs aren't read" "$(cat $T/tabs.ran 2>/dev/null)" ""
# A second talk tab in one repo (Curtis, 2026-11-20, 08:24): past the names of the open tabs, from
# va-tabs list --json, the first free " 2", " 3", ... as ops-handoff bumps a name, in the title and -n.
tabs() { local n; print -n '['; for n in "$@"; do print -rn -- "{\"name\": \"$n\", \"tab\": \"x\"},"; done; print '{"name": "coordinator"}]' }
talk_named() {  # talk_named <what> <name>: the last run titled the tab and named the session <name>
  check "$1: the title and -n" "$(args)" \
    "$(quoted tab new --worktree $ID1 --id $TAB "--title=$2" --input "cd ${(qq)W1} && ${(qq)TH}/.claude/bin/talk -n ${(qq)2} ")"
}
tabs > $T/tabs.json
HOME=$TH run --talk; check "open tabs, none a talk tab: exit" $? 0
check "the open tabs read once, by va-tabs list --json" "$(<$T/tabs.ran)" "list --json"
talk_named "open tabs, none a talk tab" "talk front-repo"
tabs "talk front-repo" "talk other repo" > $T/tabs.json
HOME=$TH run --talk; talk_named "one open" "talk front-repo 2"
tabs "talk front-repo" "talk front-repo 2" "talk front-repo 3" > $T/tabs.json
HOME=$TH run --talk; talk_named "three open" "talk front-repo 4"
tabs "talk front-repo" "talk front-repo 3" > $T/tabs.json
HOME=$TH run --talk; talk_named "a gap: the first free number" "talk front-repo 2"
tabs "talk front-repo 2" > $T/tabs.json
HOME=$TH run --talk; talk_named "only the second open: the plain name" "talk front-repo"
tabs "talk front-repo" > $T/tabs.json
HOME=$TH run --talk --title "talk front-repo"; talk_named "an explicit --title kept as given" "talk front-repo"
print -r -- "not json" > $T/tabs.json
HOME=$TH run --talk; check "va-tabs gives no list: exit" $? 0
talk_named "va-tabs gives no list: the plain name" "talk front-repo"
rm -f $T/tabs.json
# Not set up (decision 10, Curtis, 2026-11-18, 11:51): with Claude Code, no ~/.claude/bin/talk; with
# Copilot, no talk alias in a tab's shell (read with ZDOTDIR and HOME at the scratch HOME, whose
# .zshrc the cases write). Either way exit 3, no tab and no mark, even with a talk on the PATH.
not_set_up() {  # not_set_up <what>: the last run opened nothing and said why
  check "$1: exit 3" $2 3
  check "$1: no tab" "$(args)" ""
  local marks=($R/voice/*(N))
  check "$1: no mark" $#marks 0
  check "$1: says why" "$(grep -c "^va-new: talk isn't set up: " $T/err)" 1
}
TE="$T/empty home"; mkdir -p $TE
HOME=$TE run --talk; not_set_up "claude, no launcher in ~/.claude/bin" $?
chmod -x $TH/.claude/bin/talk
HOME=$TH run --talk; not_set_up "claude, a launcher that isn't executable" $?
chmod +x $TH/.claude/bin/talk
print -r -- "VA_AGENT=copilot" > $M/config.local.sh
HOME=$TH ZDOTDIR=$TH run --talk; not_set_up "copilot, no talk alias (a talk on the PATH)" $?
print -r -- "alias talk='copilot --agent ops-coordinator'" > $TH/.zshrc
HOME=$TH ZDOTDIR=$TH run --talk; not_set_up "copilot, a talk alias for another agent" $?
print -r -- "alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk --model m'" > $TH/.zshrc
HOME=$TH ZDOTDIR=$TH run --talk; check "with Copilot and the alias: exit" $? 0
# The same name on Copilot, as -n after --no-ask-user, where the ops-talk opener passes it.
check "with Copilot: talk without its ask_user form, titled and named talk <folder>" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk front-repo" --input "cd ${(qq)W1} && talk --no-ask-user -n 'talk front-repo' ")"
rm -f $T/talk.ran; typed
check "with Copilot: the typed input" "$(<$T/talk.ran)" "path $W1 3 --no-ask-user -n talk front-repo"
VA_AGENT_ARGS="--model m" HOME=$TH ZDOTDIR=$TH run --talk --title "talk topic"
check "with Copilot: an explicit --title wins, and VA_AGENT_ARGS come after the name" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk topic" --input "cd ${(qq)W1} && talk --no-ask-user -n 'talk topic' --model m")"
tabs "talk front-repo" > $T/tabs.json
HOME=$TH ZDOTDIR=$TH run --talk
check "with Copilot: one open, the second is talk <folder> 2" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk front-repo 2" --input "cd ${(qq)W1} && talk --no-ask-user -n 'talk front-repo 2' ")"
rm -f $T/tabs.json
print -rl -- "VA_AGENT=copilot" "VA_COORDINATOR=coo-copilot" > $M/config.local.sh
HOME=$TH ZDOTDIR=$TH run --talk
check "VA_COORDINATOR doesn't change the talk launcher" "$(args)" \
  "$(quoted tab new --worktree $ID1 --id $TAB "--title=talk front-repo" --input "cd ${(qq)W1} && talk --no-ask-user -n 'talk front-repo' ")"
rm -f $M/config.local.sh $TH/.zshrc
HOME=$TH run --talk --prompt-file $P; check "--talk with a prompt file: exit" $? 2
check "--talk with a prompt file: says why" "$(<$T/err)" "va-new: --talk takes no prompt file"
HOME=$TH run --talk --chat; check "--talk with --chat: exit" $? 2
check "--talk with --chat: no tab" "$(args)" ""
rm -f $T/focused
HOME=$TH run --talk; check "--talk with no worktree: exit" $? 2
check "--talk with no worktree: no tab" "$(args)" ""

# The Start router's new tab in a named repo (specs/start-router-actions.md, settled 2): Y's path in
# the given worktree, in front, with no --background and no --timeout, the focused worktree ignored.
print -r -- "--in, a focused worktree elsewhere"
print -r -- $ID1 > $T/focused
run --in $ID2; check "exit" $? 0
check "the arguments: Y's, in that worktree" "$(args)" "$(quoted tab new --worktree $ID2 --id $TAB --input "cd ${(qq)W2} && coo ")"
check "an empty voice mark" "$(wc -c < $R/voice/$SESSION | tr -d ' ')" 0
check "prints the worktree and tab" "$(<$T/out)" "$ID2 $TAB"
check "logged" "$(tail -1 $R/delivery.log | cut -d' ' -f2-)" "va-new $SESSION worktree=$ID2 tab=$TAB folder=$W2"
rm -f $T/coo.prompt; typed
check "the typed input runs coo with no prompt" "$(<$T/coo.count)" 0
run; check "Y's path with no arguments still the focused worktree: exit" $? 0
check "Y's path: the arguments" "$(args)" "$(quoted tab new --worktree $ID1 --id $TAB --input "cd ${(qq)W1} && coo ")"
print -rl -- "VA_AGENT=copilot" "VA_COORDINATOR=coo-copilot" > $M/config.local.sh
run --in $ID2; check "with Copilot: exit" $? 0
check "with Copilot: Y's launcher" "$(args)" \
  "$(quoted tab new --worktree $ID2 --id $TAB --input "cd ${(qq)W2} && coo-copilot --no-ask-user ")"
rm -f $M/config.local.sh
run --in $ID2 --worktree $ID1; check "--in with --worktree: exit" $? 2
check "--in with --worktree: no tab" "$(args)" ""
run --worktree $ID1 --in $ID2; check "--worktree then --in: exit" $? 2
check "--worktree then --in: says why" "$(<$T/err)" "va-new: --in and --worktree together"
run --in ""; check "an empty --in: exit" $? 2
check "an empty --in: says why" "$(<$T/err)" "va-new: --in needs a value"
check "an empty --in: no tab" "$(args)" ""
run --in "%2Fnowhere%2F"; check "--in a worktree with no folder: exit" $? 2
check "--in a worktree with no folder: no tab" "$(args)" ""
run --in $ID2 --chat; check "--in with --chat: exit" $? 2
check "--in with --chat: no tab" "$(args)" ""
HOME=$TH run --in $ID2 --talk; check "--in with --talk: exit" $? 2
check "--in with --talk: no tab" "$(args)" ""
rm -f $T/focused

print "$pass passed, $fail failed"
(( fail == 0 ))
