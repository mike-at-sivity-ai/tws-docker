# TWS in Docker

## Getting Started

### 1. Create a `.env` file

Copy [.env.example](.env.example) to `.env` and fill it in (`cp .env.example .env`). The essentials:

```bash
IB_ACCOUNT=<your IB username>
# wrap password in single quotes if $, /, or \ are present
IB_PASSWORD='<your IB password>'
AUTHELIA_DOMAIN=tws.upshon.net
API_KEY=<random string for the REST API>

# Optional (defaults shown)
TRADING_MODE=live            # live | paper
TZ=America/Chicago           # container timezone; restart times below use it
AUTO_RESTART_TIME=11:45 PM   # daily TWS restart (no 2FA needed)
COLD_RESTART_TIME=07:05      # Sunday full re-login (needs IB Key 2FA)
READ_ONLY_API=no             # yes blocks order placement through the API
TWS_JAVA_HEAP=2048m
ALERT_WEBHOOK_URL=           # e.g. https://ntfy.sh/<your-topic>: alerts when the API goes down
```

Any characters are fine in the password: it is passed to IBC as an argument, never substituted into a file.

**Use a dedicated IB username for this container.** One IB username allows one session at a time. If the container shares your everyday login, logging in on your phone or desktop kicks the container off (and the reverse). IB lets you add a second username to the same account for free; market data subscriptions are per username, so check the fees.

### 2. Generate Authelia secrets and password hash

Create the secrets directory and generate random keys:

```bash
mkdir -p authelia/secrets
tr -dc 'A-Za-z0-9!@#%^&*' </dev/urandom | head -c 64 > authelia/secrets/jwt_secret
tr -dc 'A-Za-z0-9!@#%^&*' </dev/urandom | head -c 64 > authelia/secrets/session_secret
tr -dc 'A-Za-z0-9!@#%^&*' </dev/urandom | head -c 64 > authelia/secrets/storage_encryption_key
chmod 600 authelia/secrets/*
```

Generate an argon2id password hash for your chosen login password:

```bash
docker run --rm authelia/authelia:4.39.28 \
  authelia crypto hash generate argon2 --password 'your-password-here'
```

Copy the output hash into `authelia/users_database.yml`:

```yaml
users:
  mike:
    displayname: "Mike"
    password: "$argon2id$v=19$..."   # paste hash here
    email: mike@localhost
    groups:
      - admins
```

### 3. Start the stack

```bash
docker compose up -d
```

Access the TWS desktop at [https://tws.upshon.net](https://tws.upshon.net). You will be redirected to the Authelia login page. On first login, you will be prompted to register a TOTP device (Google Authenticator or Authy).

The TWS API listens on IB's default port: **7496** (live) or **7497** (paper). In this compose file it is reachable only from the `api` service, never from outside Docker. See [api/TWS_API_REFERENCE.md](api/TWS_API_REFERENCE.md).

### Local development

`docker-compose.dev.yml` runs TWS alone, published on `127.0.0.1` only:

```bash
docker compose -f docker-compose.dev.yml up -d --build
```

Desktop at http://localhost:6080/vnc.html, API at `localhost:7496` (live) or `localhost:7497` (paper). Settings persist in `jts/user-settings/`.

---

## Architecture

```
Browser → nginx-proxy-manager (TLS) → nginx (port 6080) → Authelia (auth check) → noVNC (port 6081, internal) → Xvnc (port 5900)
```

| Service | Port | Access | Purpose |
|---------|------|--------|---------|
| nginx | 6080 | public | Reverse proxy with Authelia forward-auth |
| Authelia | 9091 | internal only | Authentication portal (password + TOTP) |
| noVNC | 6081 | internal only | Web-based VNC client |
| Xvnc | 5900 | inside the container only | VNC server (set `VNC_PASSWORD` to allow raw VNC clients) |
| TWS API | 7496 / 7497 | `api` service only | Interactive Brokers API (live / paper) |

Inside the `tws` container, supervisord runs Xvnc, openbox, tint2, noVNC, socat, TWS (via [IBC](https://github.com/IbcAlpha/IBC)) and the alert watcher, and restarts any that die. TWS's own API socket listens on a loopback port (7496/7497 + 10000). socat publishes it on the default port and only accepts sources in `API_ALLOWED_RANGE`, because TWS sees every forwarded client as `127.0.0.1` and can't filter them itself.

---

## Running TWS

### Settings

Everything TWS saves (`jts.ini`, layouts, API configuration) lives in the `tws_settings` volume (`jts/user-settings/` in dev), so it survives rebuilds. That volume is the only copy: `StoreSettingsOnServer` is off.

On first start with an empty volume, the container seeds `jts.ini` and `tws.xml` from `jts/seed/` if you put them there. These files contain account numbers: `jts/seed/` and `jts/user-settings/` are gitignored, keep it that way.

### 2FA and restarts

- **Daily:** TWS restarts at `AUTO_RESTART_TIME` without asking for 2FA.
- **Weekly:** IB requires a full login with IB Key 2FA. IBC does this as a cold restart on Sunday at `COLD_RESTART_TIME`, so pick a time you can approve the push notification. Until you do, the API is down.
- **If another session takes over the login**, TWS exits and is deliberately *not* restarted automatically (restarting would kick your other session out, and the two would fight). The container stays up and the healthcheck turns unhealthy. Restart with `docker compose restart tws`.

Set `ALERT_WEBHOOK_URL` to be notified when the API has been down for 5 minutes and when it comes back. The container's health is also visible in `docker ps`.

### Stopping

`docker compose stop` asks IBC to close TWS tidily so it saves its settings (allowed up to 2 minutes).

### Upgrading

- **TWS:** the image installs IB's `stable` channel at build time. Rebuild (`docker compose build --pull tws`) to pick up a new release. Build with `--build-arg TWS_CHANNEL=latest` for IB's newer, less tested channel.
- **IBC, noVNC:** pinned in the [Dockerfile](Dockerfile). For IBC, update both `IBC_VERSION` and `IBC_SHA256`.
- **Authelia, nginx:** pinned in [docker-compose.yml](docker-compose.yml).

---

## Authentication

Access is protected by [Authelia](https://www.authelia.com/) with:

- **Password** — argon2id-hashed, stored in `authelia/users_database.yml`
- **TOTP** — 6-digit time-based code via Google Authenticator or Authy
- **Session expiry** — sessions expire after 8 hours, or 1 hour of inactivity

### Registering a TOTP device

Authelia registers TOTP devices via an identity verification link that it writes to a local file (no SMTP required). If you need to register a new TOTP device or re-register after losing access to your authenticator app, use the Authelia CLI directly — this bypasses the email step entirely:

```bash
ENCRYPTION_KEY=$(sudo cat authelia/secrets/storage_encryption_key)
docker exec tws-authelia authelia storage user totp generate mike \
  --sqlite.path /data/db.sqlite3 \
  --encryption-key "$ENCRYPTION_KEY"
```

This outputs an `otpauth://` URI. To view it as a scannable QR code in the terminal:

```bash
ENCRYPTION_KEY=$(sudo cat authelia/secrets/storage_encryption_key)
docker exec tws-authelia authelia storage user totp generate mike \
  --sqlite.path /data/db.sqlite3 \
  --encryption-key "$ENCRYPTION_KEY" | \
  grep -o 'otpauth://[^ ]*' | xargs qrencode -t UTF8
```

Scan the QR code with your authenticator app. The secret is stored immediately in the database — no further steps needed.

### Reading the notification file

When Authelia sends a notification (password reset link, device registration link), it writes to a local file instead of sending email. Read it with:

```bash
# From the host
sudo cat /var/lib/docker/volumes/tws-docker_authelia_data/_data/notification.txt

# Or from inside the container
docker exec tws-authelia cat /data/notification.txt
```

The file always contains the most recent notification. Copy the link from the file and open it in your browser to complete the flow.

### Changing your password

Update the hash in `authelia/users_database.yml`:

```bash
docker run --rm authelia/authelia:4.39.28 \
  authelia crypto hash generate argon2 --password 'new-password'
```

Paste the output into `authelia/users_database.yml`. Authelia hot-reloads this file — no restart needed.

---

## Notes

- `authelia/users_database.yml` and `authelia/secrets/` are excluded from git — keep backups somewhere safe.
- nginx receives HTTP from the TLS-terminating upstream proxy. It trusts the `X-Forwarded-Proto: https` header from that proxy and passes it to Authelia. Do not expose port 6080 directly to the internet without TLS in front.
- The TWS API has no authentication of its own. It is not published to the host. If a client on the host needs it, publish `127.0.0.1:7496:7496` and add the Docker gateway address to `API_ALLOWED_RANGE` (see the comment in [docker-compose.yml](docker-compose.yml)).
- On Apple Silicon, TWS runs under x86-64 emulation: enable Rosetta in Docker Desktop's settings.
