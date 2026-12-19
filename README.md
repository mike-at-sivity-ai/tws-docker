# TWS in Docker

Interactive Brokers Trader Workstation (TWS) running in a container on this machine, with:

- the TWS desktop in your browser (noVNC)
- the TWS API on IB's default port, for your own programs
- automatic login, daily restart and weekly re-login handled by [IBC](https://github.com/IbcAlpha/IBC)

Everything is published on `127.0.0.1` only: nothing is reachable from other machines.

## Getting started

### 1. Create a `.env` file

```bash
cp .env.example .env
```

Fill in `IB_ACCOUNT` and `IB_PASSWORD`. Any characters are fine in the password: it is passed to IBC as an argument, never substituted into a file. The other settings are optional and explained in [.env.example](.env.example).

**Use a dedicated IB username for this container.** One IB username allows one session at a time. If the container shares your everyday login, logging in on your phone or desktop kicks the container off (and the reverse). IB lets you add a second username to the same account for free; market data subscriptions are per username, so check the fees.

### 2. Start it

```bash
docker compose up -d --build
```

Approve the IB Key notification on your phone when TWS logs in.

| What | Where |
|------|-------|
| TWS desktop | http://localhost:6080/vnc.html |
| TWS API, live | `localhost:7496` (when `TRADING_MODE=live`, the default) |
| TWS API, paper | `localhost:7497` (when `TRADING_MODE=paper`) |
| Raw VNC | `localhost:5900` (only when `VNC_PASSWORD` is set) |

Only the port for the current trading mode accepts API connections.

On Apple Silicon, TWS runs under x86-64 emulation: turn on Rosetta in Docker Desktop's settings, or it will be slow.

---

## How it works

Inside the container, supervisord runs Xvnc, openbox, tint2, noVNC, socat, TWS (via IBC) and the alert watcher, and restarts any that die.

TWS's own API socket listens on a loopback port (7496/7497 + 10000) with "localhost only" on. socat publishes it on the default port once TWS is listening. IBC sets TWS's port at every start, so it can't drift.

## Running TWS

### Settings

Everything TWS saves (`jts.ini`, layouts, API configuration) lives in `jts/user-settings/`, so it survives rebuilds. That folder is the only copy: storing settings on IB's servers is off.

On first start with an empty settings folder, the container seeds `jts.ini` and `tws.xml` from `jts/seed/` if you put them there. These files contain account numbers: `jts/seed/` and `jts/user-settings/` are gitignored, keep it that way.

### 2FA and restarts

- **Daily:** TWS restarts at `AUTO_RESTART_TIME` without asking for 2FA. IB requires a daily restart or logoff; it can't be turned off.
- **Weekly:** IB requires a full login with IB Key 2FA. IBC does this as a cold restart on Sunday at `COLD_RESTART_TIME`, so pick a time you can approve the notification. Until you do, the API is down.
- **If another session takes over the login**, TWS exits and is deliberately *not* restarted automatically (restarting would kick your other session out, and the two would fight). The container stays up and its health shows as unhealthy. Restart it with the TWS icon on the desktop (or right-click the desktop → *Start / show TWS*), or `docker compose restart tws`.

Set `ALERT_WEBHOOK_URL` to be notified when the API has been down for 5 minutes and when it comes back. The container's health is also visible in `docker ps`.

### Stopping

`docker compose stop` asks IBC to close TWS tidily so it saves its settings (allowed up to 2 minutes). The *Shut down* icon on the desktop (or right-click the desktop → *Shut down container...*) does the same from inside, after asking. Start again with `docker compose up -d`.

The restart policy is `on-failure`, so a clean shutdown stays down and a crash restarts. It also means the container doesn't come back by itself when Docker restarts; run `docker compose up -d`.

### Desktop icons

Down the top-left of the desktop: **TWS** (starts TWS if it was closed, otherwise brings it to the front), **Chromium**, and **Shut down**. The same actions are on the right-click desktop menu.

### Upgrading

- **TWS:** the image installs IB's `stable` channel at build time. Run `docker compose build --pull` to pick up a new release. Build with `--build-arg TWS_CHANNEL=latest` for IB's newer, less tested channel.
- **IBC, noVNC:** pinned in the [Dockerfile](Dockerfile). For IBC, update both `IBC_VERSION` and `IBC_SHA256`.
