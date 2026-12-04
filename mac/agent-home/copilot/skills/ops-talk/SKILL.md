---
name: ops-talk
description: "Open a talk tab, a new Supacode tab in front where a talk-mode session discusses a topic from this conversation by voice, starting from a context file this session writes. Use only when the user runs /ops-talk or asks to open a talk tab or to move this conversation into talk mode, with a phrase such as \"open a talk tab on this\", \"let's talk this through in talk mode\" or \"take this to a talk tab\". Not for work on talk mode itself, workshopping in this tab (`ops-workshop`), a handoff of work to a new coordinator (`ops-handoff`), or the Mac chat."
argument-hint: "[topic or direction; empty = this conversation's overall topic]"
---

# Talk

Open a talk tab on a topic from this conversation: write a context file, then start the talk launcher with it in a new tab in front, so the user's next take lands there. This session keeps its own work; nothing moves.

Topic or direction from the user (blank if none; it may also be in the user's message): $ARGUMENTS

## The context file

Write it with the file-creation tool in your scratchpad directory (absolute path, no spaces in it), such as `<scratchpad>/talk-<yyyymmdd-hhmmss>.md`, a new file each time. Leave it in place: the talk session reads it as it starts. Its reader has seen none of this conversation and will discuss, not execute, so follow `ops-handoff`'s "The reader" (point to what's on disk, write down what's only in this conversation) and do no investigation beyond what the file needs. Plain text, in short labeled sections, leaving out any that would be empty:

1. **Background:** the general background that frames the topic: what the work is and why, and where it lives (the absolute repo path and the branch).
2. **Direction:** the specific direction the user asked for or you suggest, such as a topic to drill into or a decision to make. With none, say it's a broad discussion of this conversation's overall topic.
3. **Settled:** what's already decided, and whose each decision is (the user's are settled).
4. **Open:** the open points and questions.
5. **Files:** the specs, docs and code that matter, by absolute path, with what to look for in each.
6. **Asking session:** this session's name, found as "This session's name" below says, so the talk can send its outcome back here. With no name, say so.

### This session's name

Before writing the file, run one shell call, with no other reads or checks:

`/usr/bin/python3 -I ~/.copilot/skills/ops-handoff/names.py --short 'talk <the topic in two to four words>'`

It prints one JSON line; keep it for "Launch it". The asking session is named by `recap_session_id`, as it is, with this session's name. The helper sets it only when this session runs as `ops-coordinator`, the one agent that takes a recap sent to it as the user's request. When it is null, write that the asking session takes no recap message, and leave out its name, so the talk tab puts the recap's line on screen for the user instead. If the call fails, the Supacode test hasn't run: reply as the end of "Launch it" says.

## Launch it

1. **Check that talk is set up.** Talk mode is optional, and the new tab runs `talk`, the alias that starts the `ops-talk` agent; without it a tab's shell would find the system's own `talk` command. Check the alias in one shell call, with the voice checkout's own test (found from the voice hooks file):

   ```sh
   hooks=${COPILOT_HOME:-$HOME/.copilot}/hooks/voice.json
   checkout=$(jq -r '[.. | .bash? | strings | capture("^'"'"'?(?<p>/.*?)/mac/hooks/").p] | first // empty' "$hooks" 2>/dev/null)
   zsh -fc 'source "$1/mac/config.sh" 2>/dev/null && va_talk_probe && va_talk_alias_ok && print ready || print "not set up"' talk-check "$checkout"
   ```

   It prints `ready` when a tab's shell has the talk alias, running `copilot` with `--agent ops-talk`. With `not set up`, open no tab: tell the user talk isn't set up on this Mac, with the fix, and stop. The fix: beside `coo`'s alias in the shell setup (`~/.zshrc.local`), add `alias talk='copilot --disable-builtin-mcps --allow-all --agent ops-talk'`, with `coo`'s `--model` if it has one, then open a new tab.
2. **Name it** with the helper's `name` from "This session's name": it becomes the tab title and the session name, already unused and bumped as needed.
3. **Open the tab**, inside Supacode (the helper's `supacode` is true), from the shell tool, with the name and the absolute path in place of the placeholders, and everything after `--input` in single quotes:

   `supacode tab new --worktree "$SUPACODE_WORKTREE_ID" --title '<name>' --input 'talk --no-ask-user -n "<name>" -i "Read <context file> and open the talk on it."'`

   There is no `--background`, unlike `ops-handoff`: the talk tab opens in front, since the user talks there next. The first prompt only names the file, never holds its text, for the reason `ops-handoff` gives. The command's exit status is the check.
4. **Reply** with one short line naming the talk tab and saying it's open in front, and end it with a quiet line: a last paragraph starting with the bold label `**Quiet:**` and that line for the screen. In any tab, the voice hook stays silent for such a reply, so this tab, now in the background, plays no waiting tone and queues nothing; the talk tab's first reply is the answer. In a coordinator, this is its quiet line in place of a spoken block.

Outside Supacode (the helper's `supacode` is false), if the helper call fails, or if `supacode tab new` fails, your reply is the line to give a talk session the user opens themselves, `Read <context file> and open the talk on it.`, followed only by what your own reply rules require at the end.
