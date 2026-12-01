#!/bin/bash
#
# update-core.sh: move this Tunnelblick fork (SwiftUI interface) onto the newest upstream Tunnelblick release
#
# The fork is a few commits on top of an upstream release tag. This script:
#   1. finds the newest upstream release (stable by default),
#   2. creates a new branch "swiftui-ui-<version>" and rebases the fork's commits onto that release,
#   3. rebuilds the third-party programs (OpenVPN, OpenSSL, ...) from scratch, because a new release usually
#      changes them and the build otherwise keeps the old ones,
#   4. builds the Release app (and .dmg), and
#   5. with --install, replaces /Applications/Tunnelblick.app with the new build.
#
# Usage:
#   ./update-core.sh                 Update to the newest stable release and build it
#   ./update-core.sh --install       ...and install it (asks for your Mac password)
#   ./update-core.sh --check         Only report whether a newer release exists (exit 0 = up to date, 10 = newer exists)
#   ./update-core.sh --beta          Include beta releases when looking for the newest release
#   ./update-core.sh --tag v10.0.4   Use this exact upstream tag
#   ./update-core.sh --rebuild       Build (and with --install, install) the current branch without updating
#   ./update-core.sh --no-build      Only create the rebased branch; do not build
#   ./update-core.sh --help
#
# The current branch is left untouched; if the rebase hits a conflict nothing is changed and the conflicting
# files are listed (resolve them by hand, or ask Claude).
#
# Must be run from a path WITHOUT spaces (the third-party build fails otherwise), e.g. ~/Dev/Tunnelblick.

set -u

UPSTREAM_URL_PATTERN='github.com[/:]Tunnelblick/Tunnelblick(\.git)?$'
BRANCH_PREFIX="swiftui-ui-"
PARKED_OPENVPN="third_party/sources/openvpn/openvpn-2.5_git_37160ee"   # Not built on this Mac (see note below)

MODE="update"
INCLUDE_BETAS=0
WANTED_TAG=""
INSTALL=0
BUILD=1

# --------------------------------------------------------------------------------------------------------------
# Helpers

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\n\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    sed -n '3,27p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

# Newest upstream release tag (vX.Y.Z, or also vX.YbetaNN with --beta)
newest_tag() {
    local pattern='^v[0-9]+(\.[0-9]+)*$'
    if [ "$INCLUDE_BETAS" = "1" ]; then
        pattern='^v[0-9]+(\.[0-9]+)*(beta[0-9]+)?$'
    fi
    # sort -V orders "v10.1beta04" after "v10.1"; put each beta before its release instead
    git tag -l 'v*' | grep -E "$pattern" \
        | sed -E 's/^(v[0-9.]+)$/\1~release/; s/beta/~beta/' \
        | sort -V | tail -1 \
        | sed -E 's/~release$//; s/~beta/beta/'
}

# "10.0.3 (build 6610)" from an upstream tag's TBVersionString.txt / TBBuildNumber.txt
version_of_tag() {
    local v b
    v="$(git show "$1:tunnelblick/TBVersionString.txt" 2>/dev/null | tr -d '[:space:]')"
    b="$(git show "$1:tunnelblick/TBBuildNumber.txt"   2>/dev/null | tr -d '[:space:]')"
    printf '%s (build %s)' "${v:-?}" "${b:-?}"
}

park_openvpn_2_5() {
    # OpenVPN 2.5 (a git snapshot) needs automake 1.16 and is not needed for current VPN servers, so it is left out
    # of the build on this Mac: its folder is removed from the working tree only (never committed).
    if [ -d "$PARKED_OPENVPN" ]; then
        rm -rf "$PARKED_OPENVPN"
        info "Left OpenVPN 2.5 out of the build (working tree only)"
    fi
}

unpark_openvpn_2_5() {
    # Put the folder back from git so the working tree is clean for the rebase
    if git ls-tree -d --name-only HEAD "$PARKED_OPENVPN" | grep -q . && [ ! -d "$PARKED_OPENVPN" ]; then
        git checkout -- "$PARKED_OPENVPN" || die "Could not restore $PARKED_OPENVPN from git"
    fi
}

# --------------------------------------------------------------------------------------------------------------
# Arguments

while [ $# -gt 0 ]; do
    case "$1" in
        --check)   MODE="check" ;;
        --rebuild) MODE="rebuild" ;;
        --install) INSTALL=1 ;;
        --no-build) BUILD=0 ;;
        --beta)    INCLUDE_BETAS=1 ;;
        --tag)     shift; WANTED_TAG="${1:-}"; [ -n "$WANTED_TAG" ] || die "--tag needs a tag, e.g. --tag v10.0.4" ;;
        -h|--help) usage ;;
        *)         die "Unknown option '$1' (see --help)" ;;
    esac
    shift
done

# --------------------------------------------------------------------------------------------------------------
# Preflight

cd "$(dirname "$0")" || die "Cannot cd to the script's folder"
REPO="$(pwd)"

git rev-parse --git-dir >/dev/null 2>&1 || die "$REPO is not a git repository"

case "$REPO" in
    *" "*) [ "$MODE" = "check" ] || die "This folder's path has a space in it; the third-party build fails there. Use a copy in a path without spaces (e.g. ~/Dev/Tunnelblick)." ;;
esac

UPSTREAM_REMOTE=""
for r in $(git remote); do
    if git remote get-url "$r" | grep -Eq "$UPSTREAM_URL_PATTERN"; then
        UPSTREAM_REMOTE="$r"
        break
    fi
done
[ -n "$UPSTREAM_REMOTE" ] || die "No git remote points to github.com/Tunnelblick/Tunnelblick. Add one with:
    git remote add upstream https://github.com/Tunnelblick/Tunnelblick.git"

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$CURRENT_BRANCH" != "HEAD" ] || die "Not on a branch (detached HEAD). Check out the fork's branch first."

# The upstream release the current branch is built on
CURRENT_BASE="$(git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD 2>/dev/null)" \
    || die "Cannot find the upstream release this branch is based on"

if [ "$MODE" != "rebuild" ]; then
    say "Fetching upstream releases from '$UPSTREAM_REMOTE' (can take a minute)"
    git fetch --tags --quiet "$UPSTREAM_REMOTE" || die "git fetch from $UPSTREAM_REMOTE failed"

    if [ -n "$WANTED_TAG" ]; then
        git rev-parse -q --verify "refs/tags/$WANTED_TAG" >/dev/null || die "No upstream tag '$WANTED_TAG'"
        TARGET_TAG="$WANTED_TAG"
    else
        TARGET_TAG="$(newest_tag)"
        [ -n "$TARGET_TAG" ] || die "Could not find any upstream release tags"
    fi

    info "Fork branch:     $CURRENT_BRANCH"
    info "Based on:        $CURRENT_BASE  $(version_of_tag "$CURRENT_BASE")"
    info "Newest release:  $TARGET_TAG  $(version_of_tag "$TARGET_TAG")"

    if [ "$TARGET_TAG" = "$CURRENT_BASE" ] || git merge-base --is-ancestor "$TARGET_TAG" "$CURRENT_BASE"; then
        say "Already on the newest release ($CURRENT_BASE). Nothing to update."
        exit 0
    fi

    if [ "$MODE" = "check" ]; then
        BETA_ARG=""; [ "$INCLUDE_BETAS" = "1" ] && BETA_ARG=" --beta"
        say "A newer release is available: $TARGET_TAG. Run ./update-core.sh${BETA_ARG} --install to update."
        exit 10
    fi
fi

# --------------------------------------------------------------------------------------------------------------
# Rebase the fork onto the new release

if [ "$MODE" = "update" ]; then
    unpark_openvpn_2_5
    if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
        park_openvpn_2_5
        git status --short --untracked-files=no | sed 's/^/    /'
        die "You have uncommitted changes (above). Commit or stash them first, then run this again."
    fi

    NEW_BRANCH="${BRANCH_PREFIX}${TARGET_TAG#v}"
    git rev-parse -q --verify "refs/heads/$NEW_BRANCH" >/dev/null \
        && die "Branch $NEW_BRANCH already exists. Delete it (git branch -D $NEW_BRANCH) or check it out and use --rebuild."

    FORK_COMMITS="$(git rev-list --count "$CURRENT_BASE..HEAD")"
    say "Moving $FORK_COMMITS fork commit(s) from $CURRENT_BASE onto $TARGET_TAG, on new branch $NEW_BRANCH"
    git log --oneline "$CURRENT_BASE..HEAD" | sed 's/^/    /'

    git switch --quiet -c "$NEW_BRANCH" || die "Could not create branch $NEW_BRANCH"
    if ! git rebase --quiet --onto "$TARGET_TAG" "$CURRENT_BASE"; then
        CONFLICTS="$(git diff --name-only --diff-filter=U)"
        git rebase --abort
        git switch --quiet "$CURRENT_BRANCH"
        git branch -D --quiet "$NEW_BRANCH"
        park_openvpn_2_5
        printf '\n    Conflicting files:\n%s\n' "$(printf '%s\n' "$CONFLICTS" | sed 's/^/      /')"
        die "Upstream $TARGET_TAG changed the same lines as the fork. Nothing was changed; you are still on $CURRENT_BRANCH.
    Resolve by hand:  git switch -c $NEW_BRANCH && git rebase --onto $TARGET_TAG $CURRENT_BASE
    (or ask Claude to do it), then run ./update-core.sh --rebuild"
    fi
    info "Rebased cleanly. Previous branch $CURRENT_BRANCH is unchanged."
fi

park_openvpn_2_5

if [ "$BUILD" != "1" ]; then
    say "Done (not built, because of --no-build). Build it with: ./update-core.sh --rebuild"
    exit 0
fi

# --------------------------------------------------------------------------------------------------------------
# Build

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    # xcode-select may point at the Command Line Tools, which cannot build the app
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [ "$MODE" = "update" ]; then
    say "Cleaning third-party programs so the new release's OpenVPN/OpenSSL are built"
    make -C third_party clean >/dev/null || die "make clean in third_party failed"
fi

BUILD_DIR="tunnelblick/build"
LOG="$BUILD_DIR/update-core-build.log"
mkdir -p "$BUILD_DIR"

if [ -d "$BUILD_DIR/Release" ]; then
    rm -rf "$BUILD_DIR/Release-previous" 2>/dev/null
    mv "$BUILD_DIR/Release" "$BUILD_DIR/Release-previous" \
        || die "Could not move the old build out of the way ($BUILD_DIR/Release)"
    info "Previous build kept in $BUILD_DIR/Release-previous"
fi

say "Building the Release app (10-30 minutes when the third-party programs are rebuilt). Log: $LOG"
( cd tunnelblick && xcodebuild -target Tunnelblick -configuration Release -sdk macosx build ) > "$LOG" 2>&1
BUILD_STATUS=$?
if [ $BUILD_STATUS -ne 0 ] || ! grep -q "BUILD SUCCEEDED" "$LOG"; then
    grep -E "^/.*error: |BUILD FAILED" "$LOG" | sort -u | head -20 | sed 's/^/    /'
    die "Build failed (see $LOG)"
fi

APP="$BUILD_DIR/Release/Tunnelblick.app"
[ -x "$APP/Contents/MacOS/Tunnelblick" ] || die "Build said it succeeded but $APP is incomplete"

BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
say "Built Tunnelblick $BUILT_VERSION"
info "App: $REPO/$APP"
info "Dmg: $REPO/$BUILD_DIR/Release/Tunnelblick.dmg"
info "OpenVPN versions inside:"
ls "$APP/Contents/Resources/openvpn" | grep openvpn- | sed 's/^/      /'

# --------------------------------------------------------------------------------------------------------------
# Install

if [ "$INSTALL" != "1" ]; then
    say "Not installed. To install it, run: ./update-core.sh --rebuild --install  (or copy the app by hand)"
    exit 0
fi

if pgrep -f "/Contents/Resources/openvpn/.*/openvpn" >/dev/null; then
    die "A VPN is still connected. Disconnect all VPNs in Tunnelblick, then run: ./update-core.sh --rebuild --install"
fi

say "Installing into /Applications (asks for your Mac password)"
if pgrep -f "/Applications/Tunnelblick.app/Contents/MacOS/Tunnelblick" >/dev/null; then
    osascript -e 'tell application "Tunnelblick" to quit' >/dev/null 2>&1
    for _ in $(seq 1 20); do
        pgrep -f "/Applications/Tunnelblick.app/Contents/MacOS/Tunnelblick" >/dev/null || break
        sleep 1
    done
    pgrep -f "/Applications/Tunnelblick.app/Contents/MacOS/Tunnelblick" >/dev/null && die "Tunnelblick did not quit. Quit it from its menu and try again."
fi

if [ -d /Applications/Tunnelblick.app ]; then
    OLD_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' /Applications/Tunnelblick.app/Contents/Info.plist 2>/dev/null | tr ' ()' '-__')"
    TRASHED="$HOME/.Trash/Tunnelblick-${OLD_VERSION:-old}-$(date +%Y%m%d-%H%M%S).app"
    sudo mv /Applications/Tunnelblick.app "$TRASHED" || die "Could not move the old app to the Trash"
    info "Old app moved to $TRASHED"
fi
sudo ditto "$APP" /Applications/Tunnelblick.app || die "Could not copy the new app into /Applications"

open /Applications/Tunnelblick.app
say "Installed Tunnelblick $BUILT_VERSION. On first launch it asks for your password once more to secure itself."
info "If it warns that it is not digitally signed: tick 'Do not warn about this again' (expected for your own build)."
