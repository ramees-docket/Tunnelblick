# Updating the Tunnelblick Core (runbook for agents)

Follow this when asked to "update Tunnelblick", "update the core", "move the fork to the latest release",
"check for a new Tunnelblick version" or similar. It moves this fork (Tunnelblick with a SwiftUI interface)
onto the newest upstream Tunnelblick release **while keeping the fork's UI and features**, builds it, and
gets it installed.

The work is done by `./update-core.sh` at the root of this repository. Your job is to run it, handle what
it cannot (merge conflicts, build failures), verify the result, and hand the install step to the user.

---

## 1. Facts you need first

| What | Value |
|---|---|
| Build folder (use this one) | `~/Dev/Tunnelblick` |
| Other copy | `~/Documents/Code Search/Tunnelblick`: cannot build (path has spaces; the third-party build fails). Never run the script there. |
| Fork branches | `swiftui-ui-<version>`, one per upstream release (e.g. `swiftui-ui-10.0.3`). The newest one is the current fork. |
| Fork commits | A few commits on top of an upstream tag `vX.Y.Z`. See them with `git log --oneline $(git describe --tags --abbrev=0 --match 'v[0-9]*')..HEAD` |
| Upstream remote | Whichever remote points to `github.com/Tunnelblick/Tunnelblick` (in `~/Dev/Tunnelblick` it is `origin`; in the Code Search copy it is `upstream` and `origin` is the user's fork `ramees-docket/Tunnelblick`). The script finds it itself. |
| Default target | Newest **stable** release. Betas only if the user asks (`--beta`). |
| Installed app | `/Applications/Tunnelblick.app`, owned by root. Replacing it needs the user's Mac password. |

Why not the in-app updater: it installs the **official** Tunnelblick, which would delete the fork's UI. In this
fork it is disabled for app updates (`tunnelblick/TBUpdater.m` shows a "run update-core.sh" notice instead).
Never re-enable it and never tell the user to download the official .dmg as an "update".

---

## 2. Rules

- **Never type or ask for the user's password, and never run `sudo` yourself.** The install step is the user's:
  give them the command and wait.
- **The user must disconnect all VPNs before installing.** Ask them; don't disconnect for them.
- Keep the user's current branch untouched (the script creates a new branch). Never delete old `swiftui-ui-*`
  branches, never force-push, and never push without asking.
- Never commit `CLAUDE.md`, `.claude/` or `docs/swiftui-notes/` (they are in `.gitignore` on purpose).
- Don't run `brew install automake` (wrong version for OpenVPN 2.5). Don't build from a path with spaces.
- The VPN engine (OpenVPN handling, `tunnelblickd`, installer, scripts) must stay exactly as upstream ships it.
  Only the fork's own changes get carried forward.
- Report outcomes faithfully: if the build fails or you could not verify something, say so.

---

## 3. Procedure

### Step 1: Check

```bash
cd ~/Dev/Tunnelblick
git status --short --untracked-files=no | grep -v openvpn-2.5_git
./update-core.sh --check
```

- Exit code `0` and "Already on the newest release": tell the user they are up to date, with the version. Stop.
- Exit code `10` and "A newer release is available: vX": tell the user which version, then continue.
- The `openvpn-2.5_git_37160ee` folder showing as deleted is normal (it is deliberately left out of the build).

### Step 2: Make sure the working tree is clean

The script refuses to run with uncommitted changes. If `git status` shows other changes:

- If they are the user's in-progress work, **ask** whether to commit them (show the file list) or stash them.
- Don't commit someone's half-finished work without asking.

### Step 3: Update and build

This takes 10-30 minutes (OpenSSL and OpenVPN compile from source). Run it in the background if your
harness supports that.

```bash
./update-core.sh            # newest stable release
./update-core.sh --beta     # only if the user asked for betas
./update-core.sh --tag v10.0.4   # only if the user named a version
```

It creates branch `swiftui-ui-<version>`, rebases the fork onto the new tag, runs `make clean` in
`third_party`, and builds the Release app into `tunnelblick/build/Release/` (the previous build is kept in
`tunnelblick/build/Release-previous/`). Build log: `tunnelblick/build/update-core-build.log`.

Outcomes:

- **"Rebased cleanly" + "Built Tunnelblick ..."**: go to Step 4.
- **"Upstream vX changed the same lines as the fork"**: nothing was changed. Resolve the conflict (section 4),
  then run `./update-core.sh --rebuild`.
- **"Build failed"**: see section 5.

### Step 4: Verify the build

```bash
APP=tunnelblick/build/Release/Tunnelblick.app
/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $APP/Contents/Info.plist
ls $APP/Contents/Resources/openvpn/
strings $APP/Contents/MacOS/Tunnelblick | grep -c "disconnectOnScreenLockAndDoNotReconnect"
strings $APP/Contents/MacOS/Tunnelblick | grep -c "restackStatusPanels"
nm $APP/Contents/MacOS/Tunnelblick | grep -c DetailsWindowController
```

Check that:

1. The version is the new release (e.g. `10.0.4 (build 66xx) Unsigned`).
2. The OpenVPN folders match the new release's `third_party/sources/openvpn/` (minus `openvpn-2.5_git_*`).
   If they still show the old versions, the third-party build was stale: run `make -C third_party clean`,
   then `./update-core.sh --rebuild`.
3. The three fork checks print numbers greater than 0 (the screen-lock preference, the status-panel stacking,
   and the SwiftUI windows are in the binary).

### Step 5: Install (the user does this)

Tell the user to disconnect every VPN in Tunnelblick, then run:

```bash
cd ~/Dev/Tunnelblick && ./update-core.sh --rebuild --install
```

(`--rebuild` reuses the already-built third-party programs, so this is quick.) It refuses if a VPN is still
connected, quits Tunnelblick, moves the old app to the Trash, copies the new one in and opens it. On first
launch Tunnelblick asks for the password once more to secure itself, and may warn that it is "not digitally
signed": that is expected (ad-hoc signed build); the user can tick "Do not warn about this again".

After they confirm, verify:

```bash
/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" /Applications/Tunnelblick.app/Contents/Info.plist
```

Then ask them to connect their VPN(s) and confirm the SwiftUI windows look as before.

### Step 6: Finish

- Ask before pushing the new branch to the user's fork (`git@github.com:ramees-docket/Tunnelblick.git`).
- The Code Search copy is not updated automatically. Offer to sync it: in that folder,
  `git fetch ~/Dev/Tunnelblick swiftui-ui-<version>:swiftui-ui-<version>` then `git switch swiftui-ui-<version>`
  (only if its working tree is clean; ask otherwise).
- Report: old version → new version, OpenVPN/OpenSSL versions bundled, branch name, whether conflicts were
  resolved (which files and how), what was verified, and what is still pending (install, VPN test, push).

---

## 4. Resolving rebase conflicts

Start the rebase by hand (the script printed the exact command):

```bash
git switch -c swiftui-ui-<version>
git rebase --onto <newTag> <oldTag>
git diff --name-only --diff-filter=U     # conflicting files
```

Principle: **take upstream's version of everything, then re-apply the fork's small change on top.** The fork
only adds things; it should never undo an upstream change.

Files the fork touches outside `tunnelblick/SwiftUI/` (the likely conflict spots):

| File | What the fork adds | How to resolve |
|---|---|---|
| `tunnelblick/defines.h` | Preference keys `disconnectOnScreenLockAndDoNotReconnect` and `useClassicInterface` in the preference arrays | Keep upstream's arrays, add the two fork keys back (each line ends with `\`). |
| `tunnelblick/en.lproj/Localizable.strings` | A few English strings at the end | Keep both sides. Run `plutil -lint` on it afterwards. |
| `tunnelblick/MenuController.m` | Hooks guarded by `[TBSwiftUIBridge useNewInterface]` (open SwiftUI windows instead of the classic ones), screen-lock observer | Keep upstream's code; re-add each guarded `if ([TBSwiftUIBridge useNewInterface]) { ... }` block in the same place. |
| `tunnelblick/VPNConnection.m`, `LoginWindowController.m`, `PassphraseWindowController.m` | Small guarded hooks (state notifications, SwiftUI prompts) | Same as above. |
| `tunnelblick/StatusWindowController.h/.m` | SwiftUI status panel, panel stacking (`restackStatusPanelsAnimated:`, `releaseStatusScreenPosition`) | Keep upstream's logic; re-add the fork's `usesNewInterface` branches. |
| `tunnelblick/TBUpdater.m` | Blocks official app download/install (`isAppUpdate` checks in `internalOfferUpdateAndInstallIfUserAgrees` and `startDownloadingUpdate`) | Re-add both checks. They must stay. |
| `tunnelblick/Tunnelblick.xcodeproj/project.pbxproj` | The Swift files, bridging header, Swift build settings | Keep upstream's entries and re-add the fork's file references and build settings. Never hand-delete upstream entries. If this file is badly tangled, stop and ask the user. |
| `tunnelblick/TBSwiftUIBridge.*`, `TBGlobals.h`, `Tunnelblick-Bridging-Header.h`, `tunnelblick/SwiftUI/**` | Fork-only files | Upstream never touches these; if a build error appears here after an update, adapt the fork code to upstream's changed API. |

After resolving each commit: `git add <files>` then `git rebase --continue`. Then build with
`./update-core.sh --rebuild` and go to Step 4. If a conflict is beyond a mechanical re-apply (upstream
redesigned the area the fork hooks into), stop, explain it to the user and propose options before changing
behaviour.

Undo everything at any point: `git rebase --abort && git switch <old branch> && git branch -D swiftui-ui-<version>`.

---

## 5. Build problems

| Symptom | Fix |
|---|---|
| `xcodebuild` complains about Command Line Tools / no SDK | The script sets `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. If Xcode moved, set `DEVELOPER_DIR` yourself. |
| SDK not found (`macosx26.0` etc.) | The project pins an SDK; the script passes `-sdk macosx` to use the installed one. Keep that. |
| Third-party (OpenSSL/OpenVPN) step fails with `aclocal-1.16` | Make sure `third_party/sources/openvpn/openvpn-2.5_git_37160ee` is absent (the script removes it; it is parked at `~/Dev/parked/`). |
| App bundle incomplete (missing `Contents/MacOS/Tunnelblick` or `.lproj` folders) | Delete `tunnelblick/build/Release` and rebuild. Incremental builds of the app bundle are unreliable. |
| `rm` fails on an app bundle with "Permission denied" | A launched Tunnelblick chowns its bundle to root. `mv` it aside within the same folder instead, or ask the user to delete it. |
| Swift / Objective-C compile errors after an update | Upstream changed an API the fork calls. Fix the fork code minimally (see `CLAUDE.md` rules: MRC, Swift 5 mode, macOS 13 APIs, guarded ObjC changes). |
| `.lproj` check fails in `BuildAppsAndDmgs.sh` | Never add or remove `.lproj` folders or string catalogs. |

Grep real errors from the log with:

```bash
grep -E "^/.*error: |BUILD FAILED" tunnelblick/build/update-core-build.log | sort -u | head -20
```

(Lines containing `echo "error: ...` are Makefile text, not errors.)

---

## 6. Script reference

```
./update-core.sh                 Update to the newest stable release and build it
./update-core.sh --install       ...and install it (asks for the Mac password; user runs this)
./update-core.sh --check         Only report (exit 0 = up to date, 10 = newer release exists)
./update-core.sh --beta          Include beta releases
./update-core.sh --tag vX.Y.Z    Use this exact upstream tag
./update-core.sh --rebuild       Build the current branch without updating (add --install to install)
./update-core.sh --no-build      Only create the rebased branch
```
