#!/usr/bin/env bash
# Parse the complete wizard before running it when piped from curl.
{
set -euo pipefail

VAULT_URL="${1:-}"
HOMEPAGE="${2:-}"

BW_ID="nngceckbapebfimnlniiiahkandclblb"
BW_STORE="https://chromewebstore.google.com/detail/${BW_ID}"

if [[ ! $VAULT_URL =~ ^https://[^[:space:]/]+ || ( -n $HOMEPAGE && ! $HOMEPAGE =~ ^https?://[^[:space:]/]+ ) || $# -gt 2 ]]; then
    echo "Usage: setup-chrome.sh https://vault.example.com [https://homepage.example.com]" >&2
    exit 1
fi

if [[ $EUID -eq 0 ]]; then
    echo "Run as the logged-in desktop user, not root."
    exit 1
fi

for cmd in python3 kdialog; do
    command -v "$cmd" >/dev/null || {
        echo "Missing dependency: $cmd"
        exit 1
    }
done

# Detect Chrome installation.
if flatpak info com.google.Chrome >/dev/null 2>&1; then
    CHROME=(flatpak run com.google.Chrome)
    DATA="$HOME/.var/app/com.google.Chrome/config/google-chrome"
elif command -v google-chrome >/dev/null 2>&1; then
    CHROME=(google-chrome)
    DATA="${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome"
else
    kdialog --error "Google Chrome is not installed."
    exit 1
fi

# Discover existing Chrome profiles.
mapfile -t PROFILES < <(
    python3 - "$DATA" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
state_file = root / "Local State"

if not state_file.exists():
    sys.exit(0)

state = json.loads(state_file.read_text())

for key, profile in state.get("profile", {}).get("info_cache", {}).items():
    if not (root / key / "Preferences").exists():
        continue
    name = profile.get("name", key)
    email = profile.get("user_name") or "Not signed in"
    print(key)
    print(f"{name} — {email}")
PY
)

# Select Chrome profile.
if [[ ${#PROFILES[@]} -eq 0 ]]; then
    kdialog --error "No Chrome profiles found. Sign into Chrome first."
    exit 1
elif [[ ${#PROFILES[@]} -eq 2 ]]; then
    PROFILE="${PROFILES[0]}"
    kdialog --yesno "Configure this Chrome profile?

${PROFILES[1]}" || exit 0
else
    PROFILE=$(kdialog --title "Chrome setup" \
        --menu "Select Chrome profile to configure:" \
        "${PROFILES[@]}") || exit 0
fi

launch() {
    "${CHROME[@]}" \
        --profile-directory="$PROFILE" \
        "$@" >/dev/null 2>&1 &
}

# Install Bitwarden if necessary.
if ! compgen -G "$DATA/$PROFILE/Extensions/$BW_ID/*/manifest.json" >/dev/null; then
    launch "$BW_STORE"

    kdialog --msgbox \
"Install Bitwarden from the Chrome Web Store.

Click OK after installation."
fi

# Verify extension installation.
if ! compgen -G "$DATA/$PROFILE/Extensions/$BW_ID/*/manifest.json" >/dev/null; then
    kdialog --error "Bitwarden installation could not be verified."
    exit 1
fi

# Copy Vaultwarden URL to clipboard.
if command -v wl-copy >/dev/null 2>&1; then
    printf '%s' "$VAULT_URL" | wl-copy || true
elif command -v xclip >/dev/null 2>&1; then
    printf '%s' "$VAULT_URL" | xclip -selection clipboard || true
fi

# Configure Bitwarden.
launch "chrome-extension://${BW_ID}/popup/index.html"

kdialog --title "Configure Vaultwarden" --msgbox \
"Select Self-hosted in the Bitwarden login screen.

Server URL:
$VAULT_URL

Save the server configuration and log into
your individual Bitwarden account.

Click OK when ready."

# Disable Chrome password manager.
launch "chrome://password-manager/settings"

kdialog --title "Password manager setup" --msgbox \
"Disable these Chrome settings:

• Offer to save passwords and passkeys
• Sign in automatically

In Bitwarden, enable:
Settings → Autofill →
Make Bitwarden your default password manager.

Click OK when ready."

# Optional homepage configuration.
if [[ -n "$HOMEPAGE" ]]; then

    if command -v wl-copy >/dev/null 2>&1; then
        printf '%s' "$HOMEPAGE" | wl-copy || true
    elif command -v xclip >/dev/null 2>&1; then
        printf '%s' "$HOMEPAGE" | xclip -selection clipboard || true
    fi

    launch "chrome://settings/appearance" \
           "chrome://settings/onStartup"

    kdialog --title "Homepage setup" --msgbox \
"Configure the homepage and/or startup page:

$HOMEPAGE

Click OK when ready."

    launch "$HOMEPAGE"
fi

kdialog --title "Chrome setup" --msgbox \
"Setup wizard completed.

Chrome profile: $PROFILE
Vaultwarden: $VAULT_URL
Homepage: ${HOMEPAGE:-Unchanged}

Verify that Bitwarden autofill works correctly."
}
