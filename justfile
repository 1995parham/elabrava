VERSION := `cat VERSION`
APP := "build/Elabrava.app"
# outside ~/Documents, private to the user, and short enough for a socket
TRY := trim_end_match(env("TMPDIR", "/tmp"), "/") / "elabrava-try"

default:
    @just --list

# build/vt/GhosttyVt.xcframework from the Ghostty commit in Support/ghostty.commit
vt:
    scripts/vt.sh

# a debug build
build: vt
    swift build

# every test; arguments go to swift test
test *ARGS: vt
    swift test {{ ARGS }}

# swift-format, strict
lint:
    swift format lint --strict --recursive Package.swift Sources Tests

# swift-format, in place
format:
    swift format --in-place --recursive Package.swift Sources Tests

# Support/AppIcon.icns from Support/Logo/elabrava.svg, through build/AppIcon.iconset
icon:
    rm -rf build/AppIcon.iconset
    mkdir -p build/AppIcon.iconset
    for size in 16 32 128 256 512; do \
        rsvg-convert -w $size -h $size Support/Logo/elabrava.svg -o build/AppIcon.iconset/icon_${size}x${size}.png; \
        rsvg-convert -w $((size * 2)) -h $((size * 2)) Support/Logo/elabrava.svg -o build/AppIcon.iconset/icon_${size}x${size}@2x.png; \
    done
    iconutil -c icns -o Support/AppIcon.icns build/AppIcon.iconset

# build/Elabrava.app, signed with the "Elabrava Firma 2026" identity when the keychain has it, else ad hoc
app: vt
    swift build -c release --arch arm64
    rm -rf {{ APP }}
    mkdir -p {{ APP }}/Contents/MacOS {{ APP }}/Contents/Resources
    cp "$(swift build -c release --arch arm64 --show-bin-path)/Elabrava" {{ APP }}/Contents/MacOS/
    # The fonts: `Bundle.module` looks for the resource bundle in Contents/Resources.
    cp -R "$(swift build -c release --arch arm64 --show-bin-path)/Elabrava_ElabravaUI.bundle" {{ APP }}/Contents/Resources/
    # The bundle keeps them in `Contents/Resources/Fonts` with the command line tools and in `Fonts` with Xcode's SwiftPM.
    test -n "$(find {{ APP }}/Contents/Resources/Elabrava_ElabravaUI.bundle -path '*/Fonts/JetBrainsMono-Regular.ttf')"
    cp Support/AppIcon.icns {{ APP }}/Contents/Resources/
    # The launch agent that runs tmux's server ([tmux] launch_agent), which SMAppService finds in Contents/Library/LaunchAgents.
    mkdir -p {{ APP }}/Contents/Library/LaunchAgents
    cp Support/LaunchAgents/*.plist {{ APP }}/Contents/Library/LaunchAgents/
    # The shell integration: zsh reads shell-integration/zsh as its ZDOTDIR, bash shell-integration/bash, fish shell-integration/fish through XDG_DATA_DIRS.
    cp -R Support/shell-integration {{ APP }}/Contents/Resources/
    # gpg's pinentry and sudo's and ssh's askpass (docs/specs/secrets.md), which run the app's binary.
    cp -R Support/bin {{ APP }}/Contents/Resources/
    # The terminfo entry, which a tab's TERMINFO names. macOS's own tic, so that macOS's ncurses (6.0) reads it too.
    /usr/bin/tic -x -o {{ APP }}/Contents/Resources/terminfo Support/xterm-elabrava.terminfo
    TERMINFO={{ APP }}/Contents/Resources/terminfo /usr/bin/infocmp -x xterm-elabrava > /dev/null
    sed 's/VERSION/{{ VERSION }}/g' Support/Info.plist > {{ APP }}/Contents/Info.plist
    # A stable identity keeps the macOS folder grants from build to build; an ad-hoc signature is a new app to macOS each time.
    identity="$(security find-identity -p codesigning | awk '/"Elabrava Firma 2026"/ { print $2; exit }')"; \
        codesign --force --sign "${identity:--}" {{ APP }}
    @echo "{{ APP }} {{ VERSION }}"

# a second copy of the app with a test config and session in build/try, a control socket and a tmux server of its own, never yours
try: app
    mkdir -p build/try/elabrava
    mkdir -p -m 700 {{ TRY }}/tmux
    test -f build/try/elabrava/config.toml || {{ APP }}/Contents/MacOS/Elabrava --print-config > build/try/elabrava/config.toml
    open -n --env XDG_CONFIG_HOME="$PWD/build/try" --env ELABRAVA_STATE="$PWD/build/try/state" --env ELABRAVA_SOCKET={{ TRY }}/control.sock --env TMUX_TMPDIR={{ TRY }}/tmux {{ APP }} --args -ApplePersistenceIgnoreState YES
    @echo "in the shell of your checks: unset TMUX TMUX_PANE; export ELABRAVA_SOCKET={{ TRY }}/control.sock TMUX_TMPDIR={{ TRY }}/tmux"

# write VERSION, commit it alone, tag it and push: CI builds the release as a draft, and `just sign` publishes it
release version:
    test -z "$(git status --porcelain)" || { echo "the tree is not clean"; exit 1; }
    echo "{{ version }}" > VERSION
    git commit -qm "release {{ version }}" VERSION
    git tag -a "v{{ version }}" -m "Elabrava {{ version }}"
    git push --follow-tags

# sign the draft release that CI built with "Elabrava Firma 2026" from the login keychain, and publish it
sign version:
    scripts/sign.sh {{ version }}
