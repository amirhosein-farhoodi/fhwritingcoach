# FH Writing Coach ✏️

A small Mac app that practises English with you while you use an AI coding assistant.
Whenever a message you send has a mistake, a card pops up in a corner of your screen with
**what you wrote**, **a better version** and **a short tip**. Go through them like stories
and press **Got it** on each one.

Works with:
- **Claude Code**: in the terminal, VS Code, or the Claude desktop app's Code tab
- **Codex** (OpenAI): the Codex CLI and the apps that use your Codex settings

The ChatGPT chat app doesn't let other apps see its replies, so its corrections can't show up as cards.
The ✏️ menu → **Using the ChatGPT app?** copies an instruction you can paste into ChatGPT's
custom instructions so it still corrects you inside the chat.

## Install

1. Open `FH-Writing-Coach.dmg` and drag **FH Writing Coach** onto the **Applications** folder.
2. Open it from Applications. It isn't from the App Store, so macOS blocks it the first time:
   - Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   - Or run this once in Terminal:
     ```bash
     xattr -dr com.apple.quarantine "/Applications/FH Writing Coach.app"
     ```
3. Click **Connect** when it asks. It finds Claude Code and/or Codex on your Mac by itself.
4. Start a **new** conversation with your assistant. That's it.

## Using it

- The ✏️ icon in the menu bar shows how many corrections are waiting.
- **‹ ›** moves between cards, **Got it** ticks one off, **×** hides the card until the next mistake.
- Pick a corner (top left, top right, bottom left, bottom right) from the ✏️ menu → **Card position**,
  from the small grid button on the card, or by dragging the card. It snaps to the nearest corner.
- Long corrections scroll inside the card, so it never goes off the screen.
- ✏️ menu → **Open at login** keeps it running after a restart.

## Uninstall

✏️ menu → each assistant → **Disconnect**, then quit the app and delete it from Applications.
Saved corrections are in `~/Library/Application Support/FH Writing Coach/`.

## What connecting changes

| | Claude Code | Codex |
|---|---|---|
| Instruction | adds a "Grammar hint first" section to `~/.claude/CLAUDE.md` | same section in `~/.codex/AGENTS.md` |
| Hook | one Stop hook in `~/.claude/settings.json` | a `notify` line in `~/.codex/config.toml` |

Codex allows only one `notify` program. If you already have one, the app tells you and leaves it alone.
Nothing is sent anywhere; it all stays on your Mac.
