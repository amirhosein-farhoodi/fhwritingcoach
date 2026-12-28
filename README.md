# FH Writing Coach

macOS menu-bar app that turns your AI assistant's grammar corrections into story-style cards
you can practise and tick off. Works with **Claude Code** and **OpenAI Codex**.
User guide: [HOW-TO-INSTALL.md](HOW-TO-INSTALL.md).

## How it works

1. **Connect** adds an instruction to the assistant's global instruction file (`~/.claude/CLAUDE.md`,
   `~/.codex/AGENTS.md`) asking it to start each reply with:
   ```
   > ✏️ **Better:** "<corrected message>"
   > 💡 <tip>
   ```
2. A hook runs the app's own binary after every reply:
   - Claude Code: Stop hook in `~/.claude/settings.json` → `FHWritingCoach --fh-coach-claude` (hook JSON on stdin; reads the transcript)
   - Codex: `notify` in `~/.codex/config.toml` → `FHWritingCoach --fh-coach-codex '<json>'`
3. The binary pulls out the ✏️/💡 lines and appends them to
   `~/Library/Application Support/FH Writing Coach/corrections.jsonl`.
4. The running app polls that file every 2 s and shows unseen corrections in a floating, non-activating panel.
   Ticked ones go to `done.json`. Card corner is saved in UserDefaults (`app.fhwritingcoach.mac`).

ChatGPT (chat app) has no hook, so it isn't supported. The menu offers the instruction text to paste into custom instructions.

## Build

Needs Xcode Command Line Tools (Swift 5.9+). No Xcode project; everything is in `main.swift`.

```bash
./build.sh
```

Output: `build/FH Writing Coach.app` (universal, ad-hoc signed) and `build/FH-Writing-Coach.dmg` to share.

Command-line flags, handy for testing:

```bash
"/Applications/FH Writing Coach.app/Contents/MacOS/FHWritingCoach" --setup      # connect every installed assistant
"/Applications/FH Writing Coach.app/Contents/MacOS/FHWritingCoach" --uninstall  # disconnect all
```

## Files

- `main.swift`: the whole app (capture, setup per assistant, store, SwiftUI card, panel and menu)
- `icon.swift`: draws the app icon at build time
- `build.sh`: compile (arm64 + x86_64), bundle, sign, DMG
- `HOW-TO-INSTALL.md`: end-user guide (goes inside the DMG)

## Not done yet

- Not notarized: first launch needs Privacy & Security → Open Anyway (needs an Apple Developer ID to fix).
- Codex support is tested with sample payloads only (Codex isn't installed on the dev Mac).
