# Helping Hand

Let Claude Code see and draw on your application windows, guiding you through complex multistep tasks by showing, not doing.

**Why not use Computer Use?** To limit an agent's access to your computer and leave judgement completely to the user. 

Helping Hand is a proxy for Claude Code (or any other agent) to take screenshots and draw on a canvas overlay. It provides:

- **Access control**: you select which application/window to share, or a whole screen if you're comfortable with it. No need to give terminal Screen Recording access.
- **Structure parsing**: Claude gets fed a parsed version of the screenshot in order to accurately point to or box certain elements, instead of "guessing" where things are (when drawing)
- **Shared whiteboard**: an overlay both you and Claude can draw on. It follows the window you're sharing (so moving a window wouldn't shift drawings)
- **Step by Step Guidance**: For tasks that require multiple steps, Helping Hand lets you page through steps while revising instructions given what the user does or changes

## Interface

### Sharing app

A MacOS application. No Screen Recording or Accessibility permission needed, since the MacOS share picker only grants access to what the user picks. It runs in the background and lives in the menu bar. Ask Claude Code for help, and it asks you to let it in and pick which window to share, similar to Zoom Share your Screen. Or click the menu bar icon to share first. Going through this flow again switches to the new selection. Only when active, sharing and let in, Claude Code may use the Helping Hand MCP to start recursively taking screenshots and drawing on the whiteboard. Closing the shared window will stop sharing. 

```
[Menu tray icon] >>
Share something else
Stop sharing Application 1
```

```
Share your screen
[Windows] | Entire Screen
Window 1
Window 2
```

The shared window is highlighted, like Zoom. When active, the Overlay is visible.

#### Request to use
Every agent session has to ask before it can see or draw anything. Its first `look_at_screen` shows a prompt:

```
Nothing is shared:                             Something is shared:
Claude Code wants to use Helping Hand.         Claude Code wants to use Helping Hand.
Code · my-project                              Code · my-project
[Allow] [Deny]                                 [Share Window 1] [Share something else]
                                               [Deny]
```

```
[Allow] opens the share picker
[Share Window 1] lets it into what is already shared
[Share something else] opens the share picker. Only this session sees the new pick, the others have to ask again
[Deny] refuses this one request, so it can ask again later
```

The small line says which app and folder the session runs in, to tell sessions apart. The name is what the agent calls itself, so any program could say it is Claude Code.

Permission lasts until sharing stops or the session ends. Switching windows from the menu bar keeps it.

MacOS may forget the pick when nothing was captured for a while. Sharing then stops at the next capture, and `look_at_screen` shows the prompt again.

### Local MCP/Claude skill

#### `look_at_screen`
The Helping Hand application takes a screenshot of the shared window/screen, parses it through MacOS CV, then feeds it.

Importantly, the screenshot includes whiteboard elements the user drew.

The parse maps from text/icon/button/etc. elements to precise position on screen such that Claude Code can acurately point at things. On the other hand, some tasks have hard-to-parse interfaces, so we need ability to look at both with the parse as a supplemental aid as well
> Feasibility: reading an image is expensive. Should we default to text parse first only and make Claude ask for the screenshot?

#### `draw_on_screen`
Draws on the shared window/screen.

```
Canvas = [Element] by Claude + [Stroke] by the user, cleared when sharing stops or switches
Element = Line | Curve | Box | Arrow | Text | Highlight
```

A `Line` goes straight from point to point, a `Curve` goes smoothly through them.
Elements are pink. Purple tells a second thing apart from the first, and dashed means it isn't there yet.
A `Box | Arrow | Highlight` may be of of an element from the parse, or of arbitrary position/size.
Elements aren't grouped: the user erases them one at a time, each with its label. They fade while the pointer is near or inside them, to show what is underneath.
The app decides where labels go: never on another element, preferably where the screenshot has little detail (few sharp edges), and close by. Labels further away get a thin line to their element.
A label says what to do there in a word or short phrase, like "Open Materials" or "Set to 1.5".

#### `begin_guidance`

Activates the floating step guide. Only called after `look_at_screen` first. Makes a rough plan from what it sees.

```
begin_guidance(
  title: "Set up a GitHub deploy key",
  plan: ["Open repo settings", "Go to Deploy keys", "Click Add deploy key", ...]
)
```

The plan is only an outline, used for the step count and to show the next step in brief while Claude checks the last one. Claude writes each step in full when the user gets to it, based on the current screen.

**When to use guidance?** Only when a task requires multiple clicks on changing screens. If everything you need to click/type is visible now simply draw immediately and don't use guidance.

> Stretch: nested guidance. Split up tasks to subtasks as you go.

#### `wait_for_user`

Shows one step, then blocks until the user clicks Next or writes something in the step guide.

```
wait_for_user(
  instruction: "[Paste your key](1), then [click Add key](2)",
  image, shapes: what to draw for this step, same as draw_on_screen. `step: 1` belongs to [...](1),
  reply: answers what the user wrote, shown above the step. Without an instruction, the step stays,
  correction: true if the last step didn't work,
  remaining: ["Paste your key", "Click Add key"], only if the plan changed
)
-> done | message, with a new screenshot
 | closed | still working
```

Claude checks the screenshot against what the step should have done, then decides what to send next:

```
done, step worked      -> next step
done, step didn't work -> correction, e.g. "You're in account settings, go back to the repo"
done, user is ahead    -> skip the steps already finished
done, goal is reached  -> end_guidance
message                -> reply, and change the step or the plan if needed
closed                 -> stop, guidance is over
still working          -> call again without arguments to keep waiting
```

Example:

```
look_at_screen  -> repo page
begin_guidance  -> plan of 5 steps
wait_for_user("Click Settings")               -> done, but in account settings
wait_for_user("Go back, use the repo's tab")  -> done, in repo settings
wait_for_user("Click Deploy keys")            -> done
...
end_guidance
```

Claude Code moves tool calls to the background after 2 minutes, so `wait_for_user` returns `still working` after 100 seconds. After 20 minutes on one step, Claude stops waiting until the user writes in the chat.

#### `end_guidance`

Clears Claude's `Element`s and shows a closing message once the task is finished, then the step guide closes by itself. Sharing stays on.

### Overlay

#### Floating menu bar 
Active when sharing and the shared window is in focus. Clicking another window hides it and puts the pen or eraser away. Always there when sharing a whole screen. Similar to the Zoom floating controls while sharing screen.

```
[Pencil] shows a few colors to pick from
[Eraser] erases one thing at a time: a stroke by the user, or a shape by Claude with its label
[Clear]
[Opacity] default 1, sets opacity of all whiteboard elements
[Stop] quits sharing
```

#### Floating step guide
Active when Claude calls `begin_guidance`. Think GPS, not slideshow: shows one step at a time and reroutes when the user goes off course.

```
Set up a GitHub deploy key        3 / ~6
(1) Paste your key, then (2) click Add key
    ..............          .............
[<] [Ask or change something] [Next]
```

```
[<] shows earlier steps again, without asking Claude
[Ask or change something] sends Claude a message, e.g. "make it less reddish". Also works while Claude is busy: it reads the message before its next step is shown
[Next] asks Claude to check the step and move on
[x] ends guidance, keeps sharing
```

Each step is an instruction plus `Element`s pointing at where to act. Parts of the instruction that have an `Element` get a number, also shown in its label, and a dotted underline. Hovering one turns it orange, and the canvas highlights its `Element` and darkens everything else. Hovering an `Element` lights up its text. The guide may repeat what labels say, and has room for what it's for.

The total is approximate since Claude may revise the remaining steps.

The loop:
1. Claude calls `wait_for_user` with a step, which shows it and blocks until the user clicks Next or writes something
2. On Next, the guide shows the next step in brief, and the user waits while Claude checks a new screenshot
3. If the step worked, Claude sends the next one in full. If not, it sends a corrected step

> Feasibility: each click waits on Claude to look and respond. Is it fast enough to beat reading a list of instructions?

> Stretch: detect when a step is finished without the user clicking Done

## Architecture

Swift, shipped as one app bundle.

```
Claude Code <-stdio-> MCP server <-Unix socket-> Helping Hand app
```

Each session has its own MCP server, which keeps one connection to the app open. Permission is tied to that connection.

- **Sharing app**: SwiftUI (`MenuBarExtra`). Holds what's currently shared, picked through `SCContentSharingPicker`
- **Overlay**: AppKit, transparent `NSPanel` over the shared window. SwiftUI for the floating menu bar and step guide
- **Screenshots**: ScreenCaptureKit
- **Parsing**: Vision OCR for text, edge detection for where icons are. Claude sees what an icon is in the screenshot
- **Window following**: polls the window's position with `CGWindowList`. Drawings hide while the window moves or resizes, then reappear in the new position once it stops
- **Scrolling**: global `NSEvent` monitor for scroll events, since the window itself doesn't move. Claude's drawings hide while scrolling, then look up their element's position again once it stops
> Feasibility: drawings not tied to an element (strokes, arbitrary positions) have nothing to look up after a scroll or resize. Leave them in place, or clear them?

- **MCP server**: small CLI using the MCP Swift SDK. Only passes messages, never captures the screen itself
- **Claude skill**: `SKILL.md`, teaches the look -> draw -> wait loop
