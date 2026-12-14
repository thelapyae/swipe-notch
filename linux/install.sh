#!/bin/sh
# Swipe Notch Linux installer.
#
#   ./install.sh              install
#   ./install.sh uninstall    remove only files this installer created
#   ./install.sh --dry-run    print what would happen, change nothing
#   ./install.sh --yes        answer yes to the questions (for scripts)
#
# POSIX sh only, so a fresh Debian/Ubuntu system can run it with ./install.sh.

set -eu

MARKER='# Managed by swipe-notch linux/install.sh'
APP_NAME='Swipe Notch'
MODE=install
DRY_RUN=0
ASSUME_YES=0
SKIPPED=0
NEED_RELOGIN=0
LAST_WRITE=ok
DEPS_STATUS='ok'
GROUP_STATUS='already a member'
AUTOSTART_STATUS='not enabled'

usage() {
    cat <<'EOF'
Usage: ./install.sh [uninstall] [--dry-run] [--yes]

  no option    check dependencies and install Swipe Notch for this user
  uninstall    remove only the files this installer created
  --dry-run    print what would happen, change nothing
  --yes        answer yes to the questions (for scripts)
EOF
}

for arg in "$@"; do
    case $arg in
        uninstall) MODE=uninstall ;;
        --dry-run) DRY_RUN=1 ;;
        --yes|-y) ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *)
            printf 'Unknown option: %s\n\n' "$arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

HOME_DIR=${HOME:-}
if [ -z "$HOME_DIR" ]; then
    printf 'HOME is not set; cannot find your home directory.\n' >&2
    exit 1
fi

SCRIPT_DIR=$(CDPATH= cd -P "$(dirname -- "$0")" && pwd -P)
REPO_DIR=$(CDPATH= cd -P "$SCRIPT_DIR/.." && pwd -P)
APP_FILE=$REPO_DIR/linux/swipe_notch_app.py

BIN_DIR=$HOME_DIR/.local/bin
LAUNCHER=$BIN_DIR/swipe-notch
DATA_DIR=${XDG_DATA_HOME:-$HOME_DIR/.local/share}
MENU_FILE=$DATA_DIR/applications/swipe-notch.desktop
CONFIG_DIR=${XDG_CONFIG_HOME:-$HOME_DIR/.config}
AUTOSTART_FILE=$CONFIG_DIR/autostart/swipe-notch.desktop

show_path() {
    case $1 in
        "$HOME_DIR"/*) printf '~%s' "${1#"$HOME_DIR"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

is_managed() {
    [ -f "$1" ] && [ ! -L "$1" ] && grep -qxF "$MARKER" "$1" 2>/dev/null
}

# Write a generated file. Refuse to touch anything this installer did not
# create, so an existing user file or symlink is never overwritten.
install_file() {
    target=$1
    shift
    LAST_WRITE=ok

    if [ -L "$target" ]; then
        if [ "$DRY_RUN" = 1 ]; then
            printf 'would skip %s (existing path is a symbolic link)\n' \
                "$(show_path "$target")" >&2
        else
            printf 'skipped %s (existing path is a symbolic link)\n' \
                "$(show_path "$target")" >&2
        fi
        LAST_WRITE=skipped
        SKIPPED=1
        return 0
    fi

    if [ -e "$target" ] && ! is_managed "$target"; then
        if [ "$DRY_RUN" = 1 ]; then
            printf 'would skip %s (existing file was not created by this installer)\n' \
                "$(show_path "$target")" >&2
        else
            printf 'skipped %s (existing file was not created by this installer)\n' \
                "$(show_path "$target")" >&2
        fi
        LAST_WRITE=skipped
        SKIPPED=1
        return 0
    fi

    if [ "$DRY_RUN" = 1 ]; then
        if [ -e "$target" ]; then
            printf 'would update %s\n' "$(show_path "$target")"
        else
            printf 'would create %s\n' "$(show_path "$target")"
        fi
        return 0
    fi

    mkdir -p -- "$(dirname -- "$target")"

    if [ -e "$target" ]; then
        verb=updated
    else
        verb=created
    fi

    tmp=$target.tmp.$$
    if ! { for line in "$@"; do printf '%s\n' "$line"; done; } > "$tmp"; then
        rm -f -- "$tmp"
        printf 'could not write %s\n' "$(show_path "$target")" >&2
        LAST_WRITE=skipped
        SKIPPED=1
        return 0
    fi
    chmod 644 "$tmp"
    if ! mv -f -- "$tmp" "$target"; then
        rm -f -- "$tmp"
        printf 'could not replace %s\n' "$(show_path "$target")" >&2
        LAST_WRITE=skipped
        SKIPPED=1
        return 0
    fi

    printf '%s %s\n' "$verb" "$(show_path "$target")"
}

# Remove a generated file only when it still contains our marker.
remove_file() {
    target=$1

    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
        return 0
    fi

    if [ -L "$target" ] || ! is_managed "$target"; then
        if [ "$DRY_RUN" = 1 ]; then
            printf 'would skip %s (not created by this installer)\n' \
                "$(show_path "$target")" >&2
        else
            printf 'skipped %s (not created by this installer)\n' \
                "$(show_path "$target")" >&2
        fi
        SKIPPED=1
        return 0
    fi

    if [ "$DRY_RUN" = 1 ]; then
        printf 'would remove %s\n' "$(show_path "$target")"
        return 0
    fi

    if ! rm -f -- "$target"; then
        printf 'could not remove %s\n' "$(show_path "$target")" >&2
        SKIPPED=1
        return 0
    fi
    printf 'removed %s\n' "$(show_path "$target")"
}

confirm() {
    question=$1
    if [ "$ASSUME_YES" = 1 ]; then
        printf '%sy (--yes)\n' "$question"
        return 0
    fi

    printf '%s' "$question"
    answer=
    read -r answer || answer=
    case $answer in
        y|Y|yes|YES|Yes) return 0 ;;
        *) return 1 ;;
    esac
}

# Quote a path for a single-quoted POSIX shell string.
quote_sh() {
    printf "'"
    printf '%s' "$1" | sed "s/'/'\\\\''/g"
    printf "'"
}

# Quote a path for a Desktop Entry Exec= value.
quote_desktop() {
    printf '"'
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/%/%%/g'
    printf '"'
}

if [ "$MODE" = uninstall ]; then
    if [ "$DRY_RUN" = 1 ]; then
        printf 'Dry run: no files will be removed.\n'
    fi
    remove_file "$AUTOSTART_FILE"
    remove_file "$MENU_FILE"
    remove_file "$LAUNCHER"
    if [ "$SKIPPED" = 1 ]; then
        printf 'Uninstall finished with skipped files; see the messages above.\n' >&2
        exit 1
    fi
    if [ "$DRY_RUN" = 1 ]; then
        printf 'Dry run complete; nothing was removed.\n'
    else
        printf 'Uninstall complete.\n'
    fi
    exit 0
fi

if [ ! -f "$APP_FILE" ]; then
    printf 'Cannot find %s\n' "$APP_FILE" >&2
    printf 'Run this script from the linux/ directory of a swipe-notch checkout.\n' >&2
    exit 1
fi

if [ "$DRY_RUN" = 1 ]; then
    printf 'Dry run: no packages will be installed and no files will be changed.\n\n'
fi

# The launcher uses the system Python because a project virtualenv usually
# does not include the distro's PyGObject, GTK, or VTE bindings.
PYTHON_BIN=/usr/bin/python3
if [ ! -x "$PYTHON_BIN" ]; then
    PYTHON_BIN=python3
fi

have_gi() { "$PYTHON_BIN" -c 'import gi' >/dev/null 2>&1; }
have_gtk() {
    "$PYTHON_BIN" -c 'import gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk' >/dev/null 2>&1
}
have_vte() {
    "$PYTHON_BIN" -c 'import gi; gi.require_version("Vte", "2.91"); from gi.repository import Vte' >/dev/null 2>&1
}
have_libinput() { command -v libinput >/dev/null 2>&1; }

MISSING_PKGS=
MISSING_LABELS=
add_missing() {
    if [ -z "$MISSING_PKGS" ]; then
        MISSING_PKGS=$1
        MISSING_LABELS=$2
    else
        MISSING_PKGS="$MISSING_PKGS $1"
        MISSING_LABELS="$MISSING_LABELS, $2"
    fi
}

have_gi || add_missing 'python3-gi' 'python3 gi'
have_gtk || add_missing 'gir1.2-gtk-3.0' 'Gtk 3.0'
have_vte || add_missing 'gir1.2-vte-2.91' 'Vte 2.91'
have_libinput || add_missing 'libinput-tools' 'libinput'

if [ -z "$MISSING_PKGS" ]; then
    printf 'Dependencies found.\n'
else
    printf 'Missing: %s\n' "$MISSING_LABELS"

    if ! command -v apt-get >/dev/null 2>&1; then
        printf 'This installer only knows apt package names (Debian/Ubuntu).\n'
        printf 'Install the missing components with your distribution package manager, then run this script again.\n'
        exit 1
    fi

    DEPS_STATUS='missing'
    apt_command="sudo apt install $MISSING_PKGS"
    printf 'Install them with:\n  %s\n' "$apt_command"

    if [ "$DRY_RUN" = 1 ]; then
        printf 'Would ask: Run it now? [y/N]\n'
        DEPS_STATUS='missing (would ask)'
    elif confirm 'Run it now? [y/N] '; then
        if [ "$ASSUME_YES" = 1 ]; then
            printf 'Using apt -y because --yes was given.\n'
            # Intentionally unquoted so it expands to either nothing or -y.
            apt_yes=-y
        else
            apt_yes=
        fi
        if ! sudo apt install $apt_yes $MISSING_PKGS; then
            printf 'Package installation failed. Fix the error above and re-run.\n' >&2
            exit 1
        fi
        if have_gi && have_gtk && have_vte && have_libinput; then
            DEPS_STATUS='ok'
            printf 'Dependencies installed.\n'
        else
            printf 'Some dependencies are still missing after the install.\n' >&2
            exit 1
        fi
    else
        printf 'Skipped. Swipe Notch will not start until these are installed.\n'
        DEPS_STATUS='missing (not installed)'
    fi
fi

CURRENT_USER=$(id -un 2>/dev/null || printf '%s' "${USER:-}")
if [ -z "$CURRENT_USER" ]; then
    printf 'Could not determine your user name.\n' >&2
    exit 1
fi

if [ "$(id -u)" = 0 ]; then
    GROUP_STATUS='running as root'
elif id -nG "$CURRENT_USER" 2>/dev/null | tr ' ' '\n' | grep -qx 'input'; then
    GROUP_STATUS='already a member'
else
    printf "\nThe 'input' group is needed to read touchpad gestures.\n"
    printf "It also lets your user read all input devices, including keyboards.\n"
    printf 'Add yourself with:\n  sudo usermod -aG input $USER\n'

    if [ "$DRY_RUN" = 1 ]; then
        printf 'Would ask: Add yourself now? [y/N]\n'
        GROUP_STATUS='would ask'
    elif confirm 'Add yourself now? [y/N] '; then
        if sudo usermod -aG input "$CURRENT_USER"; then
            NEED_RELOGIN=1
            GROUP_STATUS='added; log out and back in'
            printf 'Added %s to input. Log out and back in for it to take effect.\n' \
                "$CURRENT_USER"
        else
            printf 'Could not add %s to the input group.\n' "$CURRENT_USER" >&2
            GROUP_STATUS='not added'
        fi
    else
        printf 'Skipped. Four-finger gestures will not work until you join input.\n'
        GROUP_STATUS='not added'
    fi
fi

write_launcher() {
    install_file "$LAUNCHER" \
        '#!/bin/sh' \
        "$MARKER" \
        "exec $PYTHON_BIN $(quote_sh "$APP_FILE") \"\$@\""
    if [ "$LAST_WRITE" = ok ] && [ "$DRY_RUN" = 0 ]; then
        chmod 755 "$LAUNCHER"
    fi
}

write_menu_entry() {
    install_file "$MENU_FILE" \
        "$MARKER" \
        '[Desktop Entry]' \
        'Type=Application' \
        "Name=$APP_NAME" \
        'Comment=Terminal panel for AI agent CLIs' \
        "Exec=$(quote_desktop "$LAUNCHER")" \
        'Icon=utilities-terminal' \
        'Terminal=false' \
        'Categories=Utility;' \
        'StartupNotify=false'
}

write_autostart_entry() {
    install_file "$AUTOSTART_FILE" \
        "$MARKER" \
        '[Desktop Entry]' \
        'Type=Application' \
        "Name=$APP_NAME" \
        'Comment=Start the Swipe Notch terminal panel at login' \
        "Exec=$(quote_desktop "$LAUNCHER")" \
        'Icon=utilities-terminal' \
        'Terminal=false' \
        'X-GNOME-Autostart-enabled=true'
}

printf '\n'
write_launcher
write_menu_entry

printf '\n'
if [ "$DRY_RUN" = 1 ]; then
    printf 'Would ask: Start Swipe Notch when I log in? [y/N]\n'
    AUTOSTART_STATUS='would ask'
elif confirm 'Start Swipe Notch when I log in? [y/N] '; then
    write_autostart_entry
    if [ "$LAST_WRITE" = ok ]; then
        AUTOSTART_STATUS='enabled'
    else
        AUTOSTART_STATUS='not enabled (existing file kept)'
    fi
else
    printf 'Skipped login autostart.\n'
    AUTOSTART_STATUS='not enabled'
fi

printf '\nSummary\n'
printf '  dependencies: %s\n' "$DEPS_STATUS"
printf '  input group:  %s\n' "$GROUP_STATUS"
printf '  launcher:     %s\n' "$(show_path "$LAUNCHER")"
printf '  app menu:     %s\n' "$(show_path "$MENU_FILE")"
printf '  autostart:    %s\n' "$AUTOSTART_STATUS"
printf '  app path:     %s\n' "$APP_FILE"
printf '\n'

if [ "$DRY_RUN" = 1 ]; then
    printf 'Dry run complete; nothing was changed.\n'
    exit 0
fi

if [ "$DEPS_STATUS" != 'ok' ]; then
    printf 'Remaining step: install the missing dependencies, then re-run this script.\n'
elif [ "$NEED_RELOGIN" = 1 ]; then
    if [ "$AUTOSTART_STATUS" = 'enabled' ]; then
        printf 'Remaining step: log out and back in; Swipe Notch starts at login, then pull down with four fingers.\n'
    else
        printf 'Remaining step: log out and back in, open Swipe Notch from the app menu, then pull down with four fingers.\n'
    fi
elif [ "$GROUP_STATUS" = 'not added' ]; then
    printf 'Remaining step: add yourself to the input group to use four-finger gestures.\n'
elif [ "$AUTOSTART_STATUS" = 'enabled' ]; then
    printf 'Next step: pull down with four fingers (Swipe Notch starts at login).\n'
else
    printf 'Next step: open Swipe Notch from the app menu, then pull down with four fingers.\n'
fi

if [ "$SKIPPED" = 1 ]; then
    printf 'Some files were skipped; see the messages above.\n' >&2
    exit 1
fi
exit 0
