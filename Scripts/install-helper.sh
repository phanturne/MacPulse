#!/usr/bin/env bash
set -euo pipefail

# Installs the privileged AppleSMC helper binary and a scoped sudoers rule
# allowing passwordless execution of ONLY /usr/local/bin/macpulse-smc.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$SCRIPT_DIR/macpulse-smc" ]]; then
    HELPER_SRC="$SCRIPT_DIR/macpulse-smc"
elif [[ -f "$SCRIPT_DIR/../.build/release/macpulse-smc" ]]; then
    HELPER_SRC="$SCRIPT_DIR/../.build/release/macpulse-smc"
else
    echo "Error: macpulse-smc binary not found. Run Scripts/build-app.sh first." >&2
    exit 1
fi

TARGET_BIN="/usr/local/bin/macpulse-smc"
SUDOERS_FILE="/etc/sudoers.d/macpulse-smc"
CURRENT_USER="${SUDO_USER:-$USER}"

echo "Installing macpulse-smc to $TARGET_BIN for user '$CURRENT_USER'..."
sudo mkdir -p /usr/local/bin
sudo cp "$HELPER_SRC" "$TARGET_BIN"
sudo chown root:wheel "$TARGET_BIN"
sudo chmod 755 "$TARGET_BIN"

TMP_SUDOERS="$(mktemp)"
cat > "$TMP_SUDOERS" << EOF
# Allow $CURRENT_USER to control AppleSMC charging and memory purge via macpulse-smc only
$CURRENT_USER ALL=(root) NOPASSWD: $TARGET_BIN
EOF

sudo visudo -cf "$TMP_SUDOERS"
sudo cp "$TMP_SUDOERS" "$SUDOERS_FILE"
sudo chown root:wheel "$SUDOERS_FILE"
sudo chmod 440 "$SUDOERS_FILE"
rm -f "$TMP_SUDOERS"

echo "Done! Verifying helper:"
sudo -n "$TARGET_BIN" status
