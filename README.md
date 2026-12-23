<p align="center"><img src="docs/logo.png" width="128" alt="Awake's icon: a MacBook with open eyes"></p>

# Awake

Keeps a Mac awake, and its screen on, when you want it to. It lives in the menu bar as a small MacBook with a face: eyes open when it is on, closed when it is off.

<p align="center"><img src="docs/panel.png" width="300" alt="The panel: 30 minutes left, buttons for how long to stay awake, and three switches"></p>

- **Keep awake** for a set time (or type your own, such as 48 or 1:30), with a live countdown, or until you stop it. The time left also shows in the menu bar. Right-click the icon to switch at once.
- **While Claude or Codex is working**: stays awake by itself and stops after 10 quiet minutes (adjustable).
- **Dark screen, stay unlocked**: the screen goes black but the Mac does not lock, for working on it from another device. Touch the trackpad or press a key and it lights up again. Clicks and keys made by software, such as an AI assistant at work, are meant to leave it dark.
- **While a chosen app is open.**
- **Battery protection**: stops at 20% on battery (adjustable), or works only when plugged in.
- **Screen: stays on or may lock.** The time says how long the Mac stays awake; this says whether the screen does too. If it may turn off, the Mac keeps working but can lock.

Closing the lid still puts the Mac to sleep.

## Install

Requires an Apple silicon Mac with macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh            # builds build/Awake.app and runs the self-tests
./build.sh install    # also copies it to ~/Applications and opens it
```

`build.sh` signs with your "Apple Development" certificate if you have one, otherwise ad hoc. A certificate puts your name or email in the built app, so don't share an app built that way.

## From scripts and AI assistants

While Awake is running:

```sh
~/Applications/Awake.app/Contents/MacOS/Awake on 120    # for two hours
~/Applications/Awake.app/Contents/MacOS/Awake on        # until turned off
~/Applications/Awake.app/Contents/MacOS/Awake off       # the Claude and app rules still apply
~/Applications/Awake.app/Contents/MacOS/Awake status
```

## Security

While the screen is kept on, the Mac does not lock by itself. That includes dark mode, where it only looks off. Use ⌃⌘Q to lock it when you walk away.

## Privacy

Awake needs no special permission, has no server and never goes online. To see whether Claude or Codex is busy it looks at when files in `~/.claude/projects` and `~/.codex/sessions` last changed. It never opens them. In dark mode it checks whether the keyboard, mouse or trackpad was touched, not what was typed. Settings stay in `~/Library/Application Support/Awake`.

## How it works

| File | What it does |
|---|---|
| `Core.swift` | Decides when to stay awake, and holds a standard macOS power assertion while it should |
| `Panel.swift` | The panel that opens from the menu bar |
| `Hands.swift` | Tells real touches from software clicks in dark mode |
| `main.swift` | The menu bar icon and the commands above |
| `SettingsView.swift` | The settings window |
| `Glyph.swift` | Draws the MacBook face for the menu bar and the app icon |
| `SelfTest.swift` | Tests; they never change the real screen brightness |

Dark mode uses Apple's private DisplayServices and MultitouchSupport frameworks, so a macOS update could break that part.

## License

MIT
