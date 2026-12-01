# Notes for AI agents

This repository is a fork of Tunnelblick with a SwiftUI interface (see "SwiftUI Interface.markdown").

- **Updating to a newer upstream Tunnelblick release** ("update Tunnelblick", "update the core", "check for a new
  version"): follow **"Updating the Tunnelblick Core.markdown"** exactly. It uses `./update-core.sh`.
  Never use Tunnelblick's in-app updater or the official .dmg for this: they replace the fork with the official app.
- Build only from a path without spaces (`~/Dev/Tunnelblick`), per "Building Tunnelblick from Source Code.markdown".
- Never run `sudo` or enter the user's password; installing into /Applications is the user's step.
- Never commit `CLAUDE.md`, `.claude/` or `docs/swiftui-notes/`.
