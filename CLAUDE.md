# Skills Manager

Native SwiftUI macOS app that shows which Claude Code skills and plugins are installed, how to invoke them and where they work, and installs new ones from a pasted link or command. The point is clarity for people who don't use the terminal. See `README.md` for install, build and sandbox mode.

## Working here

- Explain things in plain English and avoid jargon.
- Confirm who owns visual design at the start of each UI phase. The bar is high; show designs for approval before building them.
- Specs live in `docs/superpowers/specs/`, plans in `docs/superpowers/plans/`.
- When you learn something that should outlast the session, add it here or under `docs/`, so it reaches every machine. This repo is public: no personal, account or credential details.

## Commands

- Test: `cd SkillsManagerCore && swift test`
- Generate the Xcode project: `xcodegen generate`. Run it after adding files or changing `project.yml`, or a build can "succeed" while skipping new files or using old settings.
- Install a local build: `scripts/install-local.sh` (`--home-depot` for that flavor). On a Mac that runs the app, do this after merging app changes, so there is exactly one copy, in `/Applications`.
- Building and GUI checks need a Mac with Xcode 26+.

## Git

- `main` is linear: rebase-merge PRs. Auto-merge is not available.
- After a merge, delete the branch (local and remote) and any clean, stale worktree.
- Building can add a Sparkle pin to `SkillsManagerCore/Package.resolved`. Discard it.

## Releases

1. On the PR branch, bump `MARKETING_VERSION` in `project.yml` and add `release-notes/X.Y.Z.md` (plain English; draft it, then get approval).
2. Rebase-merge, then `git tag vX.Y.Z origin/main && git push origin vX.Y.Z`.
3. Watch `release.yml`. It builds, notarizes and publishes both DMGs and both appcasts.
4. Put the new version and each DMG's sha256 in both casks in `henrykkim/homebrew-tap`, then copy those casks to `packaging/homebrew/`.

- A suffixed tag (`v1.2.3-rc1`) publishes a pre-release, which leaves the update feeds alone. Use it to rehearse.
- Don't rename or recreate `release.yml`: its run number is the build number Sparkle compares.
- Always write the cask as `henrykkim/tap/skills-manager`. An unrelated app in homebrew/cask has the same short name.
- Hardened runtime stays off for local builds (Sparkle would crash at launch). CI turns it on.
- Release builds need `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` or notarization rejects them.
- Keep `buildArchitectures: useTargetSettings` on both schemes, or XcodeGen 2.47+ drops Intel support (0.6.0 shipped that way). `scripts/check-architectures.sh` guards it in CI.
- `${VAR:-default}` doesn't work in xcconfig values. Override on the `xcodebuild` line.

## Two apps, one repo

`SkillsManager` and `SkillsManagerHomeDepot` differ in the bundled `Catalogs/*/Recommendations.json`, name, bundle ID and update feed. The general catalog is empty, so it shows no recommendations. The Home Depot list is only for things that can't be installed from inside Claude, with no internal plugins.

## Technical facts

- A skill's invocation command comes from its **folder** name. Frontmatter `name` is display only.
- `resolvingSymlinksInPath()` strips `/private`. Use `realpath(3)` when matching FSEvents paths.
- claude.ai cloud skills have no API. Read them from `~/Library/Application Support/Claude/local-agent-mode-sessions/skills-plugin/`.
- `npx skills` records installs in `~/.agents/.skill-lock.json`, keyed by folder name. Pass multiple skill names as separate arguments, not comma-joined.
- Sandbox mode (`SKILLS_MANAGER_HOME`) must not touch real data. Get the usage file and settings from `ClaudePaths` (`usageStoreFile`, `makeDefaults()`), never `UserDefaults.standard` or the system folders. macOS ignores the folder in a `UserDefaults` suite path, so each sandbox gets its own suite name instead.
- Plugin manifest `repository` may be a string or an object.
- "Used" means explicitly invoked. Usage is read from `~/.claude/projects/**/*.jsonl`. The Cowork path for usage is unverified.
- Apple FoundationModels is only a fallback for messy pasted text, after the deterministic parser. Gate it with `#available(macOS 26, *)` and weak-link it; the minimum stays macOS 14. Always verify its answer before showing a preview.

## Sidebar title (has broken twice)

- Keep `.labelStyle(.titleAndIcon)` on `titleMenu`, or macOS 27 shows only the chevron.
- Keep the flanking spacers as `ToolbarItem { Spacer() }`, never `ToolbarSpacer`.
- `.toolbar(removing:)` must be on the sidebar view.

## Install drop-down

- It is an `NSPopover` shown directly (`InstallPopover.swift`), not SwiftUI's `.popover`. On macOS 27 that one closes when you switch apps, even with `interactiveDismissDisabled`, and it snaps to new sizes while the heading dips.
- Anchor it to the window's content view at the + button's position, never to the toolbar item: SwiftUI replaces toolbar items on every library refresh, which closes the popover. The button is found by its label, "Install".
- Cap its height to the room under the toolbar (`InstallPanelSizing`), or macOS flips it above the toolbar as it grows.
- The paste box is our own text view because `TextEditor` drops links into the middle of existing text.

## Open items

- Later: a broader design rethink, including sidebar navigation and grouping by project; then per-agent toggles and an Updates view.
