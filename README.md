# Clawd

A friendly desktop buddy for your Mac. Clawd, the orange Claude Code mascot (rounder and softer here), sits on your desktop, pulls 20 different faces, thinks out loud while Claude Code or Codex is working, and falls asleep when you step away. Click him for a breakdown of your Claude and ChatGPT usage.

Clawd is a fan project. It isn't affiliated with Anthropic or OpenAI.

<p align="center">
  <img src="docs/faces.png" width="760" alt="Clawd's 20 faces: wave, happy hop, giggle, love-struck, surprised, confused, yawn, dizzy, cool shades, celebrate, worried, deflated, grumpy, wink, dance, shy, sneeze, flex, snack time and twirl">
</p>

## Install

Needs macOS 26 or later, on Apple silicon or Intel.

**With Homebrew:**

```bash
brew install --cask jojoboss1/tap/clawd
```

Update with `brew upgrade --cask clawd`.

**Or download it:** get `Clawd-<version>.zip` from the [latest release](https://github.com/Jojoboss1/clawd/releases/latest), unzip it and drag **Clawd** into Applications.

**The first time you open it:** Clawd isn't notarized by Apple yet, so macOS says it can't check it. Click **Done**, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about Clawd. You do this once per version.

Turn on **Launch at login** in Clawd's Settings to keep him around. If you connected your Claude plan, click **Disconnect** in Settings → Sources before you delete the app, so Claude Code's status line goes back to how it was.

## Build and run

To build it yourself you need macOS 26 and Xcode 26 or later, plus [xcodegen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
./build.sh run
```

| Command | What it does |
|---|---|
| `./build.sh` | Builds `build/Clawd.app` (Release) |
| `./build.sh run` | Builds, quits any running Clawd, and opens the new one |
| `./build.sh test` | Runs the unit tests of both packages |
| `CONFIG=Debug ./build.sh` | Debug build, with the Debug menu always visible |

Copy `build/Clawd.app` to `/Applications` to keep it. Turn on **Launch at login** in Settings.

### Making a release

```bash
./release.sh 1.2.0 notes.md
```

It builds Clawd for Apple silicon and Intel, unpacks the zip fresh and checks it (signature, both architectures, version, that it starts), publishes it on GitHub Releases and updates the Homebrew cask in [Jojoboss1/homebrew-tap](https://github.com/Jojoboss1/homebrew-tap) from `Packaging/clawd.rb`. `notes.md` says what changed and is optional. `DRY_RUN=1 ./release.sh 1.2.0` builds and checks without publishing. Commit and push first: it publishes what's on `main`.

## Using Clawd

- **Click** him: the usage breakdown opens. He also reacts.
- **Double-click**: a random face.
- **Drag** him anywhere. Throw him hard and he gets dizzy.
- **Hover** for a few seconds: he gets shy.
- **Right-click**, or use the menu bar icon, for Play ▸ (all 20 faces), Think Out Loud, Take a Nap, Hide, Settings and Quit. Hold **Option** while opening the menu for the Debug menu.

He shows a thought cloud only when he isn't pulling a face, and the other way round. The moment you send Claude Code or Codex a message (also one you queue while it's still working) he cuts any face short and starts thinking with a "got it" thought. While it works he thinks about what it's doing (reading, editing, running commands…). When it finishes he celebrates. He can only see Claude Code (terminal, desktop app, IDE) and Codex, from their session logs; chats in the Claude or ChatGPT apps leave no logs for him to read. In quiet moments he has random thoughts, which you can turn off in Settings.

## Usage sources

<img src="docs/usage.png" width="300" align="right" alt="The usage panel with sample numbers: Claude and ChatGPT plan limits as rings, Claude Code cost estimate, Anthropic API spend against a budget, and Codex tokens">

Turn each one on or off in **Settings → Sources**. The picture shows the panel with sample numbers.

| Card | Where the numbers come from | Setup |
|---|---|---|
| Claude | Your Claude plan's 5-hour and weekly limits (Pro, Max and Ultra), as Claude Code reports them: to its status line after each reply, and in the copy it keeps for `/usage` (the `cachedUsageUtilization` part of `~/.claude.json`, refreshed every few minutes, also from the desktop app). Each number comes from whichever is newer. A 5-hour window that isn't running shows as "Not started" | Click **Connect Claude plan** once. It adds a small status line script to `~/.claude/settings.json` that saves only those numbers to `~/Library/Application Support/Clawd/claude-limits.json` and prints nothing. Your previous settings are kept as `settings.json.clawd-backup`, and **Settings → Sources → Disconnect** takes the script out again. If you already have a status line, Clawd leaves it alone. |
| Claude Code | What your Claude Code usage would cost at API prices, estimated from `~/.claude/projects` logs | None |
| ChatGPT · Codex | Your Codex 5-hour and weekly limits. By default they're read from Codex's own logs (`~/.codex/sessions`), so they update whenever you use Codex. | Optional: **Settings → Sources → Live** asks `chatgpt.com` directly using your Codex login. |
| Codex | Tokens per day from the Codex logs | None |
| Anthropic API | Your organization's spend this month, from the Admin API | Paste an Admin key (`sk-ant-admin…`) in **Settings → API Keys** |
| OpenAI API | Your organization's spend this month, from the Admin API | Paste an Admin key (`sk-admin-…`) in **Settings → API Keys** |

"Left" on the API cards is the monthly budget you set in **Settings → API Keys** minus this month's spend. Neither vendor tells an Admin key your credit balance.

Things that can't be shown: ChatGPT's chat message caps have no API at all. Anthropic Admin keys need a Console organization (individual accounts can't create one).

The ChatGPT live endpoint isn't documented, so it could change without notice. When that happens the card says so and the rest keeps working.

### Privacy

- Clawd only reads numbers, stop reasons and tool names from the logs. It never reads your prompts or code.
- It never reads your Claude Code login: the Claude card uses the numbers Claude Code hands its status line and keeps for `/usage`. From `~/.claude.json` it reads only that usage part. It never refreshes or changes your Codex login.
- Admin keys are kept in your Keychain (service `app.clawd.desktop.admin-keys`) and shown masked. Keys and tokens are never logged or written to disk in plain text.
- It only talks to `api.anthropic.com`, `api.openai.com` and (if you turn on Live) `chatgpt.com`.
- The usage cache in `~/Library/Caches/app.clawd.desktop/` holds numbers only.

## Stop the Keychain prompt for Admin keys coming back after every rebuild

Each build is signed ad hoc, so macOS treats every rebuild as a new app and asks again before it reads the Admin keys you saved. A free self-signed certificate fixes that. `build.sh` uses it automatically when it exists.

1. Open **Keychain Access** → menu **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `Clawd Local Signing`. Identity Type: **Self Signed Root**. Certificate Type: **Code Signing**. Click **Create**.
3. Run `./build.sh run` again and choose **Always Allow** once more. From now on it sticks.

## Customize

Put these files in `~/Library/Application Support/Clawd/`:

- `Phrases.json` replaces thought phrases. Use the same keys as `Packages/ClawdCore/Sources/ClawdCore/Resources/Phrases.json`; each key in your file replaces that whole list, and keys you leave out keep the built-in phrases.
- `Pricing.json` adds or overrides per-model prices (USD per million tokens), in the same format as `Packages/ClawdUsage/Sources/ClawdUsage/Resources/Pricing.json`.

## Project layout

```
App/                  The macOS app (AppKit shell + SwiftUI views)
  Windows/            Floating panel, click/drag handling, breathing
  Rendering/          Clawd's geometry, palette, renderer, props and the layered live view
  Animation/          AnimationDirector: blends idle life, emotions, thinking, sleep and drag
  Thoughts/           Thought cloud
  Usage/              Usage popover and cards
  Settings/           Settings window
  Services/           AppModel (wiring), behaviour driver, activity monitor, usage store
  Debug/              Debug menu, contact sheet and snapshot renderers
Packages/ClawdCore    Animation maths, the 20 emotions, behaviour engine, phrases, activity parsers (+ tests)
Packages/ClawdUsage   Usage providers, pricing, Keychain, threshold watcher (+ tests)
Packaging/clawd.rb    Template for the Homebrew cask that release.sh publishes
docs/                 README pictures
```

### How he's drawn

One renderer (`ClawdRenderer`, Core Graphics) draws every still: the contact sheet, the usage header, About and the app icon. On the desktop, Clawd is a small tree of Core Animation layers. His body parts are rendered once by that same renderer and then only moved each frame, so the GPU does the work; his face, arms and props are redrawn only while they change. A display link runs only while something moves. In Release builds he uses about 0.3% CPU idle, about 2% while thinking and about 4% on average during faces. The thought bubble is layers too: its cloud, shadow and dots are drawn once per phrase, and only the text redraws as it types.

### Debug renders and measurements

```bash
build/Clawd.app/Contents/MacOS/Clawd --contact-sheet ~/Desktop/clawd-emotions.png
build/Clawd.app/Contents/MacOS/Clawd --snapshots ~/Desktop/clawd-snapshots
build/Clawd.app/Contents/MacOS/Clawd --layer-check ~/Desktop/clawd-layers.png
build/Clawd.app/Contents/MacOS/Clawd --bench
```

`--snapshots` also writes the two README pictures: `faces.png` (copy it to `docs/faces.png`) and `usage-sample.png` (to `docs/usage.png`, sample numbers only). Don't publish its `usage-local.png`: that one shows your own usage.

`--layer-check` draws the same frames with the renderer (top row) and the live layer tree (bottom row), so you can check that a change looks the same in both. The bottom row is composited by Core Animation on the GPU, as on screen: `CALayer.render(in:)` is a CPU approximation that shows seams the screen doesn't have. `--bench` times one frame of each.

| Environment variable | Effect |
|---|---|
| `CLAWD_LOG=1` | Logs mode changes and frame rates to stderr |
| `CLAWD_SIMULATE=off` | Ignores real Claude Code and Codex activity (for measuring idle) |
| `CLAWD_SIMULATE=editing` | Pretends Claude Code is busy (any category: `thinking`, `reading`, `editing`, `running`, `searching`, `subagents`) |
| `CLAWD_SIMULATE=emotions` | Plays all 20 faces in a row |

A Mac whose display has gone to sleep slows Clawd's frames to about one a second, so take CPU measurements while the screen is on.

## Credits and license

Clawd's proportions follow the [Simple Claude Code Mascot "Clawd"](https://www.printables.com/model/1655582-simple-claude-code-mascot-clawd) 3D model on Printables; he's redrawn here as rounded 2D vector art. Clawd, Claude and Claude Code belong to Anthropic, and ChatGPT and Codex to OpenAI. This is an unofficial fan project, made for fun and not for sale.

The code is released under the [MIT License](LICENSE). The license covers the code, not Anthropic's or OpenAI's names or characters.
