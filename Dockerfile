FROM debian:bookworm-slim

# Workaround: deb.debian.org is unreachable from this network, so use direct mirrors.
# Build with --build-arg DEBIAN_MIRROR=deb.debian.org to restore the default.
ARG DEBIAN_MIRROR=ftp.us.debian.org
RUN sed -i \
    -e 's|deb.debian.org/debian-security|security.debian.org/debian-security|' \
    -e "s|deb.debian.org/debian\$|${DEBIAN_MIRROR}/debian|" \
    /etc/apt/sources.list.d/debian.sources

# Default timezone. Compose overrides it with TZ; IBC's restart times use it.
ENV TZ=America/Chicago \
    DEBIAN_FRONTEND=noninteractive \
    DISPLAY=:0

RUN apt-get update && \
    apt-get upgrade -y && \
    apt-get install --no-install-recommends -y \
        ca-certificates chromium libgtk-3-0 libxtst6 openbox procps python3 socat \
        supervisor tigervnc-standalone-server tigervnc-tools tint2 tzdata unzip \
        wget2 wmctrl xdg-utils xdotool && \
    rm -rf /var/lib/apt/lists/*

# --- noVNC (browser access to the desktop), pinned to release tags ----------
ARG NOVNC_VERSION=v1.7.0
ARG WEBSOCKIFY_VERSION=v0.13.0
RUN mkdir -p /opt/novnc/utils/websockify && \
    wget2 -q -O- "https://github.com/novnc/noVNC/archive/refs/tags/${NOVNC_VERSION}.tar.gz" \
        | tar -xz --strip-components=1 -C /opt/novnc && \
    wget2 -q -O- "https://github.com/novnc/websockify/archive/refs/tags/${WEBSOCKIFY_VERSION}.tar.gz" \
        | tar -xz --strip-components=1 -C /opt/novnc/utils/websockify && \
    chmod +x /opt/novnc/utils/novnc_proxy
COPY image-files/index.html image-files/tws.png /opt/novnc/

# --- IBC (automates TWS login and dialogs), checksum-verified ---------------
# To upgrade: change both values. Get the checksum with
#   curl -sSL <zip url> | shasum -a 256
ARG IBC_VERSION=3.24.2
ARG IBC_SHA256=cc097ca1dfa75413a5fbe02e4743050af15f3308eb6a97c769b3cff9850c80c5
RUN wget2 -q "https://github.com/IbcAlpha/IBC/releases/download/${IBC_VERSION}/IBCLinux-${IBC_VERSION}.zip" -O /tmp/ibc.zip && \
    echo "${IBC_SHA256}  /tmp/ibc.zip" | sha256sum -c - && \
    unzip -q /tmp/ibc.zip -d /opt/ibc && \
    rm /tmp/ibc.zip && \
    chmod a+x /opt/ibc/*.sh /opt/ibc/scripts/*.sh

# --- Chromium: TWS opens links (IBKR login pages, docs) with it -------------
ENV BROWSER=/usr/local/bin/chromium
COPY image-files/chromium-wrapper /usr/local/bin/chromium
COPY image-files/chromium/policy.json /etc/chromium/policies/managed/policy.json
COPY image-files/chromium/chromium-wrapper.desktop /usr/share/applications/chromium-wrapper.desktop
RUN chmod +x /usr/local/bin/chromium && \
    update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/local/bin/chromium 200

# --- Container plumbing ------------------------------------------------------
COPY image-files/supervisord.conf /etc/supervisor/supervisord.conf
COPY image-files/scripts/tws-env.sh /usr/local/lib/tws-env.sh
COPY image-files/scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY image-files/scripts/run-ibc image-files/scripts/run-xvnc image-files/scripts/run-socat \
     image-files/scripts/wait-for-x image-files/scripts/healthcheck image-files/scripts/tws-alert \
     image-files/scripts/tws-launch image-files/scripts/tws-shutdown /usr/local/bin/
RUN chmod a+x /usr/local/bin/entrypoint.sh /usr/local/bin/run-* /usr/local/bin/wait-for-x \
        /usr/local/bin/healthcheck /usr/local/bin/tws-alert /usr/local/bin/tws-launch \
        /usr/local/bin/tws-shutdown
# Desktop icons (and right-click menu entries): start TWS after it has been
# closed, open Chromium, shut the container down. The icons are 8-bit RGBA
# PNGs on purpose: this tint2 segfaults loading RGB or grayscale ones.
COPY image-files/desktop/tws-icon.png /usr/share/pixmaps/tws-icon.png
COPY image-files/desktop/shutdown-icon.png /usr/share/pixmaps/tws-shutdown-icon.png
COPY image-files/desktop/tws.desktop image-files/desktop/tws-shutdown.desktop /usr/share/applications/
COPY image-files/desktop/desktop-icons.tint2rc /etc/xdg/tint2/desktop-icons.tint2rc
COPY ibc/config.ini /opt/tws-docker/ibc-config.ini
COPY image-files/jts.ini.default /opt/tws-docker/jts.ini.default

# --- Everything from here on runs as an unprivileged user ------------------
# Xvnc can only create its socket directory as root, so create it here.
RUN useradd --create-home --uid 1000 --shell /bin/bash tws && \
    mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix
USER tws
WORKDIR /home/tws

# --- Trader Workstation -------------------------------------------------------
# IB only publishes moving channels ("stable" or "latest"), not fixed
# versions, so a rebuild can pick up a new TWS. "stable" is the safer channel.
ARG TWS_CHANNEL=stable
RUN wget2 -q "https://download2.interactivebrokers.com/installers/tws/${TWS_CHANNEL}-standalone/tws-${TWS_CHANNEL}-standalone-linux-x64.sh" \
        -O /tmp/tws-installer.sh && \
    chmod +x /tmp/tws-installer.sh && \
    env -u DISPLAY /tmp/tws-installer.sh -q -dir /tmp/tws-install && \
    rm /tmp/tws-installer.sh && \
    # IBC expects TWS in ~/Jts/<major version>, e.g. ~/Jts/1050. Unattended
    # installs ignore that layout, so read the version from the launcher jar
    # and move the install there, fixing the paths the installer recorded.
    version=$(ls /tmp/tws-install/jars | sed -n 's/^twslaunch-\([0-9]\+\)\.jar$/\1/p') && \
    test -n "$version" && \
    mkdir -p /home/tws/Jts && \
    mv /tmp/tws-install "/home/tws/Jts/$version" && \
    cd "/home/tws/Jts/$version" && \
    grep -rlI /tmp/tws-install tws.vmoptions .install4j | xargs sed -i "s|/tmp/tws-install|/home/tws/Jts/$version|g" && \
    # The installer records its temporary extraction dir as the JRE location;
    # point inst_jre.cfg (read by IBC) at the bundled JRE that was actually installed.
    echo "/home/tws/Jts/$version/jre" > .install4j/inst_jre.cfg && \
    echo "Installed TWS $version"

COPY --chown=tws:tws image-files/openbox/rc.xml image-files/openbox/menu.xml /home/tws/.config/openbox/
COPY --chown=tws:tws image-files/tint2/tint2rc /home/tws/.config/tint2/tint2rc
RUN xdg-mime default chromium-wrapper.desktop x-scheme-handler/http x-scheme-handler/https && \
    mkdir -p /home/tws/tws-settings /home/tws/ibc

# 7496/7497: TWS API (live/paper). 6081: noVNC. 5900: raw VNC (needs VNC_PASSWORD).
EXPOSE 7496 7497 6081 5900

HEALTHCHECK --interval=30s --timeout=10s --start-period=5m --retries=3 CMD ["/usr/local/bin/healthcheck"]

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
