<img src="helping_hand.png" width="87" alt="">

# Helping Hand

Let your coding agent see one window and draw on it, so it can guide you through complex tasks by showing, not doing.

![Claude guides the user through cutting two shapes out of a model in Blender, one step at a time](helping-hand-demo.gif)

**Why not use Computer Use?** With Computer Use, the agent takes over your mouse and keyboard. With Helping Hand, it only points. You do every click yourself, so you stay in control and learn the app along the way.

## Features

- A shared whiteboard for you and your agent. Point at things, ask questions, your agent points back
- Select what to share with your agent, no other Screen Recording or Device Control permission needed
- Step-by-step guidance to hand-hold you through hard tasks
- Local MCP usable by any agent

## Install

Requirements: macOS 15.2 or later, and Apple's Command Line Tools with the macOS 26 SDK or later (`xcode-select --install`).

### 1. Build and open the app

In the folder of this repo:

```bash
./app/build.sh && open app/build/HelpingHand.app
```

A hand appears in your menu bar. Keep the app open while you use it.

### 2. Add it to your agent

Run these in the same folder. If you move the folder later, add it again.

#### Claude Code

```bash
claude mcp add --scope user helping-hand -- "$PWD/app/build/HelpingHand.app/Contents/MacOS/helping-hand-mcp"
```

#### Codex

```bash
codex mcp add helping-hand -- "$PWD/app/build/HelpingHand.app/Contents/MacOS/helping-hand-mcp"
```

Codex stops tool calls after 60 seconds, but a guide waits longer than that while you work on a step. In `~/.codex/config.toml`, add the last line here:

```toml
[mcp_servers.helping-hand]
command = "..." # already there
tool_timeout_sec = 120
```

#### Antigravity

```bash
agy mcp add helping-hand "$PWD/app/build/HelpingHand.app/Contents/MacOS/helping-hand-mcp"
```

### 3. Try it

Start a new session and ask for help with something on your screen:

> With Helping Hand, show me how to add a drop shadow to this text.

Click **Allow**, pick the window, and follow along. The hand in the menu bar is in color while you share. Click it to stop or to share something else.
