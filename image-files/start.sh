#!/bin/bash

# Fail fast
set -Eeuo pipefail

export DISPLAY=:0

# Clear previous lockfile
rm -f /tmp/.X0-lock

# Start VNC server
Xvnc -SecurityTypes None -AlwaysShared=1 -geometry 1920x1080 :0 &

# Wait for Xvnc to be ready (socket appears when Xvnc is listening)
until [ -e /tmp/.X11-unix/X0 ]; do sleep 0.1; done

# Start noVNC server
./noVNC/utils/novnc_proxy --vnc localhost:5900 --listen 6081 &

# Start openbox
openbox &

# Start tint2 taskbar (fallback — also launched via openbox autostart)
tint2 &

if [[ ${IBC_TradingMode:-live} = "live" ]]; then
    # TWS Live
    port=7496
else
    # TWS Paper
    port=7497
fi


printf "Listening for incoming API connections on %s\n" $port
socat -d -d TCP-LISTEN:8888,fork TCP:127.0.0.1:${port} &

# Hacky way to get the major version for IB Gateway/TWS
TWS_MAJOR_VERSION=$(ls ~/Jts/ibgateway/.)

sed -i -e "s|IbLoginId=edemo|IbLoginId=$IB_USERNAME|g" ~/config.ini
sed -i -e "s|IbPassword=demouser|IbPassword=$IB_PASSWORD|g" ~/config.ini

USER_DIR=$(python3 -c "
import hashlib, sys
h = hashlib.sha1(sys.argv[1].encode()).hexdigest()
print(''.join(chr(ord('a') + int(c, 16)) for c in h))
" "$IB_USERNAME")

# Persist TWS's per-user settings (API config, layouts, etc.) across container
# recreation. If a settings dir is mounted at /root/tws-userdata, TWS's user dir
# is a symlink into it, so everything TWS saves lands on the mount.
SETTINGS_ROOT=/root/tws-userdata
if [ -d "$SETTINGS_ROOT" ]; then
    mkdir -p "$SETTINGS_ROOT/$USER_DIR"
    # A real dir here would be left over from a run without the mount: keep its files.
    if [ -d "/root/Jts/$USER_DIR" ] && [ ! -L "/root/Jts/$USER_DIR" ]; then
        cp -an "/root/Jts/$USER_DIR/." "$SETTINGS_ROOT/$USER_DIR/"
        rm -rf "/root/Jts/$USER_DIR"
    fi
    ln -sfn "$SETTINGS_ROOT/$USER_DIR" "/root/Jts/$USER_DIR"
else
    mkdir -p "/root/Jts/$USER_DIR"
fi

# Seed tws.xml from the repo only on first run; after that TWS's own saved settings win.
if ! ls "/root/Jts/$USER_DIR"/tws*.xml >/dev/null 2>&1; then
    cp /root/tws-config/tws.xml "/root/Jts/$USER_DIR/tws.xml"
fi

exec /opt/ibc/scripts/ibcstart.sh "${TWS_MAJOR_VERSION}" "--ibc-ini=/root/config.ini" "--on2fatimeout=restart"