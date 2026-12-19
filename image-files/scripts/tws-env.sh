# Shared settings for every script in the image. Source it, don't run it.
#
# TRADING_MODE is the single switch between live and paper. Everything that
# depends on it (IBC's login mode, the API port, the healthcheck) is derived
# from it here, so the pieces can't disagree.

TRADING_MODE="${TRADING_MODE:-live}"
case "$TRADING_MODE" in
    live)  API_PORT=7496 ;;   # IB's default live API port: what clients connect to
    paper) API_PORT=7497 ;;   # IB's default paper API port
    *) echo "TRADING_MODE must be 'live' or 'paper', got '$TRADING_MODE'" >&2; exit 1 ;;
esac

# TWS itself listens on a loopback-only port. socat publishes API_PORT and
# forwards to it, so TWS can keep "Allow connections from localhost only" on.
# IBC sets this port at every start (OverrideTwsApiPort), so it can't drift.
TWS_INTERNAL_PORT=$((API_PORT + 10000))

IBC_COMMAND_PORT=7462                       # IBC command server, bound to 127.0.0.1
TWS_INSTALL_DIR="$HOME/Jts"                 # read-only install, baked into the image
TWS_SETTINGS_DIR="$HOME/tws-settings"       # jts.ini + per-user settings: mount a volume here
IBC_INI="$HOME/ibc/config.ini"              # generated at start from the template
SEED_DIR=/seed                              # optional first-run jts.ini / tws.xml

# True if something is listening on TCP port $1. Reads the kernel's socket
# table instead of connecting, so it never opens a connection to TWS.
is_listening() {
    local hex
    hex=$(printf '%04X' "$1")
    awk -v p=":$hex" '$4 == "0A" && substr($2, length($2) - 4) == p { found = 1 } END { exit !found }' \
        /proc/net/tcp /proc/net/tcp6 2>/dev/null
}

export TRADING_MODE API_PORT TWS_INTERNAL_PORT IBC_COMMAND_PORT \
       TWS_INSTALL_DIR TWS_SETTINGS_DIR IBC_INI SEED_DIR
