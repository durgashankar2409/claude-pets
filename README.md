# Claude Pets

A tiny desktop pet for every Claude Code terminal you have open. Windows only.

Open 3 Claude Code terminals and you get 3 pets. Each pet shows what its own Claude is doing.

## Install

Paste this in PowerShell:

```powershell
irm https://raw.githubusercontent.com/durgashankar2409/claude-pets/main/install.ps1 | iex
```

Then open a new Claude Code terminal. Its pet appears at the bottom right of your screen.

**Update:** run the same command again. It replaces the files with the newest version.

You need Windows 10 or 11, [Claude Code](https://claude.com/claude-code) and [Node.js](https://nodejs.org).

## What the pet does

- A speech bubble shows what Claude is doing, and a 2 to 3 line summary of its reply when it finishes (made locally, zero tokens).
- It works on a laptop, reads a book when Claude reads files, and uses a magnifier when Claude searches.
- It turns **red** when that terminal needs your answer.
- It throws confetti after a big task, and falls asleep when nothing happens for 5 minutes.
- When one Claude session sends a message to another, a paper plane flies between their pets.
- Message any Claude from its pet: the message goes to that exact session, whichever window or tab is showing.
- The pet's name is the session's name. Change it with `/rename` in that terminal.
- It uses zero tokens. Everything runs on your own computer.

## How to use it

| Do this | What happens |
|---|---|
| Pencil button under the pet | Opens a message box. Type, press Enter or the send icon, and that Claude gets your message, even if its terminal is hidden |
| "To" chip in the message box | Click it to pick another pet. Your message goes straight to that Claude and a paper plane flies there |
| Click a pet | Its terminal window comes to the front |
| Drag a pet | It walks to where you put it |
| Right-click a pet | All pets close |
| Type `pet off` (or `/pet off`) in a terminal | That terminal's pet hides |
| Type `pet on` (or `/pet on`) in a terminal | It comes back |
| X button under the pet | Same as `pet off` for that pet |
| Arrow button under the pet | Hide or show the bubble |
| Mic button under the pet | Click once and talk to that terminal (uses Claude Code's own voice input). It sends when you stop talking, press Enter or click the mic again |

## Remove

```powershell
node "$env:USERPROFILE\claude-pets\install.js" remove
```

Then delete the `claude-pets` folder in your user folder.

## How it works

The installer adds Claude Code hooks to `~/.claude/settings.json` (a backup is saved next to it). The hooks run `hook.js`, which writes a small status file for each session. `pets.ps1` reads those files and draws the pets. Nothing is sent anywhere.

## Note

This is an unofficial fan project. It is not made by or affiliated with Anthropic.

MIT License.
