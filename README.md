# Skills Manager

A native macOS app that answers: **what AI-agent skills do I have, what do I
type to use them, and where do they work?** Read-only in v1 — it never
modifies your configuration.

Design: `docs/superpowers/specs/2026-07-14-skills-manager-design.md`

## Install

Download the latest `SkillsManager-<version>.dmg` from
[Releases](https://github.com/henrykkim/skills-manager/releases), open it, and
drag Skills Manager into Applications. The app is signed and notarized, so it
opens without any Gatekeeper workaround. Requires macOS 14 or later.

With Homebrew:

```bash
brew install --cask henrykkim/tap/skills-manager
```

### Skills Manager for Home Depot

The same app with a starter list of recommended plugins and skills shown on first launch (Superpowers, Agentation, Emil's Skills, Jakub's Skills). Download `SkillsManagerHomeDepot-<version>.dmg` from the latest release, or `brew install --cask henrykkim/tap/skills-manager-home-depot`. It updates on the same schedule as the general app.

## Build from source

Requires Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
xcodebuild -project SkillsManager.xcodeproj -scheme SkillsManager \
  -configuration Debug -derivedDataPath build build
open "build/Build/Products/Debug/Skills Manager.app"
```

To make a local build the one installed in /Applications (and remove any stray Debug copies):

```bash
scripts/install-local.sh
```

## Test

```bash
cd SkillsManagerCore && swift test
```

## Sandbox mode

Point the whole app at a fake home directory. Your real skills, plugins, usage
history and Skills Manager settings are not read or changed, and anything you
install goes into the fake home. Updates are off in this mode.

```bash
SKILLS_MANAGER_HOME=/path/to/fake/home \
  "build/Build/Products/Debug/Skills Manager.app/Contents/MacOS/Skills Manager"
```

## Reloading

The library reloads itself whenever a skill or plugin folder changes. If it
ever looks stale, press ⌘R to re-scan by hand.

## Installing

Click **+** in the toolbar (or press ⌘N) and paste a GitHub link, a skills.sh
link, or the install command a README shows. The app checks what it is, shows
you the skills it will add, and installs into Claude Code with one click.
Skills are installed with [`npx skills`](https://skills.sh) and plugins with
`claude plugin`, exactly as you would in a terminal — nothing is hidden.
Requires Node.js for skills.

## License

MIT — see [LICENSE](LICENSE).
