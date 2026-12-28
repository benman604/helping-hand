# TODOs

## Next

- [x] **Let the user interject.** Replace the guide's "?" with an "Ask or change something" text field. Claude gets the message right away with a fresh screenshot. It can answer without moving on, or change the step or the plan. Should also work while Claude is checking a step.
- [x] **More standard labels** (prompt). The labels on the canvas should say what to do on their own, in a word or short phrase ("Set to 1.5"). Number them if a step has multiple clicks.
    - The guide repeats those instructions on purpose. It has room for a bit more, like what a click achieves or why.
- [x] **Structured steps in the guide.** The instruction still reads as text, but each part with a marker on the canvas gets a number and a dotted underline. Hovering it highlights its marker (and vice versa on hovering a canvas marker).
- [ ] **Request to use.** The first Helping Hand call in an agent session asks the user to let that session in. Until they say yes, it gets nothing: no looking, drawing or guide.
    - Nothing shared yet: the prompt has the user pick a window or screen to share.
    - Already sharing: the prompt just asks to let this session into the current share.
    - Only if the app isn't running does a call do nothing.
    - So the user doesn't have to share before asking, and every other session or agent (or a rogue caller) has to ask for itself.
    - To build it: tie the permission to the session's open connection, not to a name it sends, since any program can claim to be Claude Code. Today every call opens a new connection.
    - A "no" only refuses that one request, so a misclick is harmless. Claude is told not to ask again unless the user wants it to.

## Guidance

- [ ] Make what's now "Not quite yet" a dynamic choice for the agent. Agent fills in a short phrase.
    - (Yellow Dot) Correct, but...
    - (Red Dot) User did the wrong thing/didn't do the task 
- [ ] Offer a choice on matters of taste, like colors, instead of picking.
- [ ] Before finishing, check that the base goal is visible on screen (there's a sunset). If Claude hasn't seen it yet, make the last step something like "Navigate so the sun is visible", so both sides can confirm.
    - Not strict: don't block on settings the user chose differently, like a higher Bloom.
- [ ] Use Helping Hand without being told to, and look at the screen before giving advice.

## Known gaps

- [ ] Drawings stay put when the content under them scrolls.
- [ ] Only the one shared window is visible, so separate windows (like Unity's Lighting window) are missed.
- [ ] Labels can still overlap in very small windows (around 300×200).
