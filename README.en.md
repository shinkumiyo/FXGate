# FXGate

[简体中文](README.md) · **English**　|　[Install](#install) · [Open the board](#open-the-board) · [Get an API key](#get-an-api-key) · [Upgrade or uninstall](#upgrade-or-uninstall)

A split-flap currency board. Enter HKD 10,000 to see the equivalent in CNY. Select **Wise** below the amount to compare the estimate with bank rates and central bank reference rates.

**Already installed?** Type `fx` on your server. Choose **1 / 2 / 3** to start/stop/restart, **4** for your URL, **5** for a domain, **6** for an API key, or **7** to upgrade. The terminal menu is in Chinese. The numbers below match it exactly.

## Install

### Linux VPS

Connect to your server over SSH. Paste this line into **Bash**, then choose **1**.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/shinkumiyo/FXGate/main/setup.sh)
```

Only have wget? Use this instead.

```bash
bash <(wget -qO- https://raw.githubusercontent.com/shinkumiyo/FXGate/main/setup.sh)
```

FXGate runs on x86_64 and ARM64 Linux with systemd. You need root or sudo, Bash, tar, gzip, sha256sum and flock. The installer detects your architecture, downloads the matching [stable release](https://github.com/shinkumiyo/FXGate/releases/latest), checks its SHA-256 digest, starts the service and enables it at boot.

- **No API key?** Press Enter. The 11 default sources work without registration.
- **No domain?** Press Enter. You can set up a domain later with `fx` and option **5**.
- **Still seeing the old menu?** Run either installation command above and choose **2** (`v0.2.4` upgrades straight into the new sequential `1–10` numbering; on `v0.2.5+` choose **7** to upgrade).

### Windows

Download [FXGate-Windows.zip](https://github.com/shinkumiyo/FXGate/releases/latest/download/FXGate-Windows.zip) for Windows x86_64. Extract it and double-click `open.cmd`. Double-click `stop.cmd` to stop the service.

## Open the board

Choose **4** to see the address. The default address, `127.0.0.1`, points to the machine running FXGate. To try a VPS installation privately, open a second terminal **on your own computer**. Replace the username and server address and run

```sh
ssh -N -L 7816:127.0.0.1:7816 user@your-server
```

Keep that terminal open and visit [http://127.0.0.1:7816](http://127.0.0.1:7816). A quiet terminal is normal. Closing it ends the tunnel while the server continues collecting rates.

### Use your own domain

**Already running standard system Caddy?** If `caddy.service` is active with `/etc/caddy/Caddyfile`, choose **5 → 1** in `fx` to add an isolated managed block with backup, validation and rollback on failure. Uninstalling removes only FXGate's block and leaves other sites intact.

**Already running Nginx, a custom Caddy or another proxy?** Choose **5 → 2** in `fx` to see the upstream (normally `http://127.0.0.1:7816`) plus ready-to-copy Caddy and Nginx examples. Add the site and certificate in your existing tools, then reload it yourself. Inside a container, loopback refers to the container itself. Check that your proxy can reach the host.

**Fresh server?** Point the domain to your VPS and allow incoming TCP 80 and 443. Choose **1** at the access prompt or **5 → 1** after installation. Enter the domain, such as `fx.example.com`. When available, FXGate extracts a separate Caddy binary from the system repository, starts `fxgate-proxy.service` and verifies HTTPS.

When a non-standard proxy or occupied port is detected, the panel explains why and shows manual instructions. FXGate leaves Nginx, custom Caddy and container proxy configs alone. Choose **5 → 3** to remove FXGate's own domain config. To refresh the dedicated Caddy binary, remove and reconfigure it. View logs with `sudo journalctl -u fxgate-proxy -n 60`.

> FXGate has no built-in sign-in. A public reverse proxy exposes the board, monitoring reports and CSV downloads. For private use, keep the SSH tunnel or restrict access at the proxy.

## Get an API key

Skip this if you only need conversions. To compare Wise with a second market estimate, connect Twelve Data.

1. [Create a Twelve Data account](https://twelvedata.com/register) or sign in.
2. Open [API Keys](https://twelvedata.com/account/api-keys) and copy your key. Keep it out of chats, screenshots and GitHub.
3. Paste it at the first installation prompt. If already installed, type `fx` and choose **6 → 1**. Input is displayed visibly so you can verify your paste; avoid screenshots or screen sharing while entering it.
4. Wait for the next collection cycle, up to about 15 minutes. In **Data quality → Sources**, expand **Twelve Data**. Check that the last successful request was after you saved the key. Open **Market** to see matched observations.

Saving a key does not validate it. If collection fails, choose **8** to check the logs, then check your key, quota and connectivity. If both sources succeed but no comparison appears, their timestamps may be too far apart. FXGate requests eight pairs per cycle and budgets up to 768 credits per day. Other applications using the same key consume additional credits.

Linux stores the key in `/etc/default/fxgate` with mode `600`. Changing it restarts an active service. Choose **6 → 2** to remove it. On Windows, create `fxgate.env` beside the executable, add `TWELVE_DATA_KEY=your-key`, then stop and reopen FXGate. Keep this file private.

## Management menu

The first screen shows installation and exit. Once installed, run `fx` or `FX`. If the shortcut is missing from your PATH, run `sudo /usr/local/bin/fxgatectl`.

| Number | Action | Direct command |
| --- | --- | --- |
| 1 | Start (or Install when not yet installed) | `fx start` |
| 2 | Stop | `fx stop` |
| 3 | Restart | `fx restart` |
| 4 | View status and address | `fx status` |
| 5 | Auto HTTPS (dedicated or standard system Caddy) or manual guide | `fx caddy` |
| 6 | Add, replace or remove an API key | `fx api` |
| 7 | Upgrade to the latest stable release | `fx upgrade` |
| 8 | Show the last 60 log entries | `fx logs` |
| 9 | Uninstall and keep your data | `fx uninstall` |
| 10 | Remove the application and its data | `fx purge` |
| 0 | Exit the menu and leave the service running | |

## Upgrade or uninstall

**Choose 7 to upgrade.** The installer fetches the latest release and skips a restart if you are already up to date. It keeps your database, settings and domain. An active service restarts briefly. A stopped service stays stopped. If startup fails, the installer attempts to restore the previous files and service state. Back up important data first, as database changes are not rolled back.

**Choose 9 if you plan to reinstall.** The database under `/var/lib/fxgate` and the configuration in `/etc/default/fxgate` remain in place. Run the installation command again when you are ready.

**Choose 10 for full removal.** Type `DELETE` to remove the service, binaries, shortcuts, keys and local data, including systemd's private state directory. Only an unchanged, verified dedicated proxy or FXGate's managed block in standard system Caddy is removed.

## Understanding rates

| Type | Sources | Use |
| --- | --- | --- |
| Market estimates | Wise and optional Twelve Data | Currency conversion and matched comparisons |
| Official reference rates | ECB, CFETS, Bank of Canada, RBA and Federal Reserve H.10 | Comparisons on common dates |
| Aggregated rates | Frankfurter | Daily rates and trends |
| Bank quotes | Bank of China, China Merchants Bank, BOCHK and HSBC Hong Kong | Customer sells the source currency and buys the target |

Wise estimates use USD cross rates. Transfer fees are excluded. Confirm terms and final payouts with the provider. Check the providers' terms before publishing or redistributing rates.

The Fed publishes H.10 weekly. FXGate checks it every 12 hours. Age indicators appear after 15 minutes for market estimates, 24 hours for bank quotes and four days for daily references. These thresholds do not account for individual market holidays.

## Monitoring

The server samples every 15 minutes with the page closed. A bundled snapshot may appear before the first collection finishes. The default Linux database is `/var/lib/fxgate/data/fxgate.db`. Run one instance per database. Set `FX_BANK=off` to disable bank collection.

FXGate tracks USD/CNY, HKD/CNY, USD/HKD, EUR/USD and USD/JPY. Detailed observations cover 168 hours, up to 672 rounds. Daily history is stored separately. Downtime leaves gaps.

With `TWELVE_DATA_KEY`, the absolute gap is `|Wise / Twelve Data − 1| × 100%`. Both sources must succeed in the same cycle, with quotes within five minutes of each other and no more than 15 minutes old at collection. The report never switches your source automatically.

| Path | Purpose |
| --- | --- |
| `/health` | HTTP service liveness |
| `/ready` | Returns 200 for a fresh, published Wise HKD/CNY estimate and 503 otherwise. Do not use it to trigger restarts |
| `/api/board` | Current board and history |
| `/api/monitor` | Seven-day summary |
| `/api/monitor.csv` | Per-cycle CSV with UTC+8 timestamps |

## Build from source

Use Go 1.24 or newer, Node.js 24 and pnpm 11. Build the frontend first so Go can embed the assets.

```sh
cd web
pnpm install --frozen-lockfile
node review.cjs
pnpm run build
cd ..
go test ./...
go vet ./...
CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o fxgate .
./fxgate
```

Use `-offline` to skip network requests. The `-refresh` flag attempts one collection and exits, respecting the 15-minute interval.

See [NOTICE.txt](NOTICE.txt) for third-party notices.
