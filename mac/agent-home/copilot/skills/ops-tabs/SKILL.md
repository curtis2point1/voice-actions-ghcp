---
name: ops-tabs
description: "List the open Supacode tabs and take the user to one by name, in any repo or session. Use when the user asks which tabs are open (\"what tabs are open\", \"which tabs do I have\", \"list my tabs\"), or to go to, switch to, jump to or be taken to a tab by its name (\"take me to the coordinator tab\", \"switch me to the X tab\", \"go to the tab called X\", \"bring up the X tab\"). Use this, not supacode commands, to take the user to an agent's tab by name. Not for what's open in the work or what's next (such as \"What's open and what's the next step?\"), the Orchestrator tab's status of every session, switching a voice, persona, model, branch or agent, bringing up a file, page or window, or opening a new tab, session or repo."
argument-hint: "[the tab's name, or nothing to list the tabs]"
---

# Tabs

The user often asks by voice: the request was spoken, and your reply is spoken back to them, so keep it short and plain.

## The script

`va-tabs`, in the voice checkout's `mac/bin/`, run by its full path from any repo, as "Where it is" below says. If the script isn't there, say the tab list isn't set up on this Mac, and stop.

- `va-tabs list` prints one line per open agent tab, tab-separated: name, state (working, idle, waiting, or empty), place (repo, or repo / worktree folder), tab ID, and `this tab` on your own tab.
- `va-tabs go <words>` goes to the tab those words name. Pass only the words of the name the user said ("coordinator" for "take me to the coordinator tab"), or a tab ID from the list.

### Where it is

Find the voice checkout from the voice hooks file, then run the script by its full path:

```sh
hooks=${COPILOT_HOME:-$HOME/.copilot}/hooks/voice.json
checkout=$(jq -r '[.. | .bash? | strings | capture("^'"'"'?(?<p>/.*?)/mac/hooks/").p] | first // empty' "$hooks")
"$checkout/mac/bin/va-tabs" list
```

With no hooks file, or no checkout in it, the script isn't there.

## Listing

When the user asks which tabs are open, run `list` and answer in one or two short sentences: the names, in the list's order, leaving out your own tab. Add a tab's state only when it is working or waiting, and its place only when two names are alike or a tab is in another repo. No IDs, no table.

## Going to a tab

Run `go` once, with the words of the name, and act on its exit code:

- **0**, "Going to <name> once this reply has been said": the script moves the user there by itself, after your reply has been spoken. Reply with one short sentence naming the tab, such as "Taking you to Coordinator.", and end your turn: no other work, tool calls or questions after it. If you end replies with a spoken block, put the sentence there. If the output says "Went to <name>." the move has already happened; say the same sentence. "<name> is this tab." means they are already here: say so.
- **3**, no tab matches: the words may be misheard. Compare them with the printed names yourself. When exactly one name is clearly what was meant, run `go` again with that tab's ID. When several could be meant, ask which one, as for 4. Otherwise say no tab matches and name the open tabs.
- **4**, several tabs match (two tabs of one name, or a name and its handoff's "<name> 2"): ask the user which one, naming each candidate (with its place or state where that tells them apart), and stop. Never pick one yourself. On their answer, run `go` with that tab's ID.
- **5**: you are a background session, which can't move the user's tabs. Say so in one sentence.
- **6**: it couldn't go (Supacode didn't answer, the tab has closed, or another tab is in front now). Say its one line, in a sentence.

Make `go` the last thing you run in the turn, and never run `supacode` focus commands yourself for these requests: the script waits for your reply to be heard before it moves the user, and moves nothing if they press a button or start a new take while it is said, or if no reply is heard within three minutes.
