#!/bin/bash
# Container entrypoint: prepares config and settings, then hands over to
# supervisord, which runs and restarts every long-lived process.
set -Eeuo pipefail

source /usr/local/lib/tws-env.sh

: "${IB_USERNAME:?IB_USERNAME must be set}"
: "${IB_PASSWORD:?IB_PASSWORD must be set}"

# A container restart keeps /tmp, so the old X server's lock and socket are
# still there. A stale socket would make wait-for-x pass before Xvnc is up.
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0

# --- IBC config -------------------------------------------------------------
# Built fresh at every start from the template, so changes to the environment
# always take effect. Credentials are NOT written here: run-ibc passes them as
# arguments, which avoids any quoting/escaping of the password.
mkdir -p "$(dirname "$IBC_INI")"
(
    umask 077
    python3 - /opt/tws-docker/ibc-config.ini "$IBC_INI" <<'PY'
import os, sys

src, dst = sys.argv[1], sys.argv[2]
overrides = {
    "OverrideTwsApiPort": os.environ["TWS_INTERNAL_PORT"],
    "ReadOnlyApi": os.environ.get("READ_ONLY_API", "no"),
    "AutoRestartTime": os.environ.get("AUTO_RESTART_TIME", "11:45 PM"),
    "ColdRestartTime": os.environ.get("COLD_RESTART_TIME", "07:05"),
    "CommandServerPort": os.environ["IBC_COMMAND_PORT"],
}
seen = set()
out = []
for line in open(src, encoding="utf-8"):
    key = line.split("=", 1)[0].strip()
    if "=" in line and not line.lstrip().startswith("#") and key in overrides:
        line = f"{key}={overrides[key]}\n"
        seen.add(key)
    out.append(line)
missing = set(overrides) - seen
if missing:
    sys.exit(f"IBC template is missing keys: {', '.join(sorted(missing))}")
with open(dst, "w", encoding="utf-8") as f:
    f.writelines(out)
PY
)

# --- TWS settings directory -------------------------------------------------
# Everything TWS saves (jts.ini, the per-user directory) lives here. Mount a
# volume on it, or settings are lost when the container is recreated.
mkdir -p "$TWS_SETTINGS_DIR"

if [ ! -f "$TWS_SETTINGS_DIR/jts.ini" ]; then
    if [ -f "$SEED_DIR/jts.ini" ]; then
        echo "Seeding jts.ini from $SEED_DIR/jts.ini"
        cp "$SEED_DIR/jts.ini" "$TWS_SETTINGS_DIR/jts.ini"
    else
        echo "Seeding default jts.ini"
        sed "s|^TimeZone=.*|TimeZone=${TZ:-America/Chicago}|" \
            /opt/tws-docker/jts.ini.default > "$TWS_SETTINGS_DIR/jts.ini"
    fi
fi

# TWS switches the whole JVM to jts.ini's TimeZone once it starts, and IBC's
# restart times are read in that zone. Keep it equal to the container's TZ on
# every start, so "11:45 PM" means the same thing everywhere.
tz="${TZ:-America/Chicago}"
if grep -q '^TimeZone=' "$TWS_SETTINGS_DIR/jts.ini"; then
    sed -i "s|^TimeZone=.*|TimeZone=$tz|" "$TWS_SETTINGS_DIR/jts.ini"
elif grep -q '^\[Logon\]' "$TWS_SETTINGS_DIR/jts.ini"; then
    sed -i "/^\[Logon\]/a TimeZone=$tz" "$TWS_SETTINGS_DIR/jts.ini"
else
    printf '\n[Logon]\nTimeZone=%s\n' "$tz" >> "$TWS_SETTINGS_DIR/jts.ini"
fi

# TWS's per-user directory name is derived from the username (SHA-1, each hex
# digit mapped to a letter). It's only needed here to seed tws.xml.
USER_DIR=$(python3 -c '
import hashlib, sys
h = hashlib.sha1(sys.argv[1].encode()).hexdigest()
print("".join(chr(ord("a") + int(c, 16)) for c in h))
' "$IB_USERNAME")
mkdir -p "$TWS_SETTINGS_DIR/$USER_DIR"

# Seed tws.xml only on first run: once TWS has saved, its own (encrypted)
# settings win and the seed is never used again.
if ! compgen -G "$TWS_SETTINGS_DIR/$USER_DIR/tws*.xml" >/dev/null && [ -f "$SEED_DIR/tws.xml" ]; then
    echo "Seeding tws.xml from $SEED_DIR/tws.xml"
    cp "$SEED_DIR/tws.xml" "$TWS_SETTINGS_DIR/$USER_DIR/tws.xml"
fi

# --- VNC password (optional) ------------------------------------------------
if [ -n "${VNC_PASSWORD:-}" ]; then
    mkdir -p "$HOME/.vnc"
    (umask 077; printf '%s\n' "$VNC_PASSWORD" | vncpasswd -f > "$HOME/.vnc/passwd")
fi

echo "Trading mode: $TRADING_MODE. API clients connect on port $API_PORT."
exec /usr/bin/supervisord -c /etc/supervisor/supervisord.conf
