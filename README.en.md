# FXGate

[简体中文](README.md) · **English**　|　[Install](#install) · [Open the board](#open-the-board) · [Get an API key](#get-an-api-key) · [Upgrade or uninstall](#upgrade-or-uninstall)

A split-flap currency board. Enter HKD 10,000 to see the equivalent in CNY. Select **Wise** below the amount to compare the estimate with bank rates and central bank reference rates.

**Already installed?** Type `fx` on your server. Choose **6** for your URL, **2** to upgrade, **8** for a domain, or **9** to add or replace an API key. The terminal menu is in Chinese. The numbers below match it exactly.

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
- **No domain?** Press Enter. You can set up a domain later with `fx` and option **8**.
- **Still seeing the old menu?** Run either installation command above and choose **2**. Next time, `fx` will open the new menu.

### Windows

Download [FXGate-Windows.zip](https://github.com/shinkumiyo/FXGate/releases/latest/download/FXGate-Windows.zip) for Windows x86_64. Extract it and double-click `open.cmd`. Double-click `stop.cmd` to stop the service.

## Open the board

Choose **6** to see the address. The default address, `127.0.0.1`, points to the machine running FXGate. To try a VPS installation privately, open a second terminal **on your own computer**. Replace the username and server address and run

```sh
ssh -N -L 7816:127.0.0.1:7816 user@your-server
```

Keep that terminal open and visit [http://127.0.0.1:7816](http://127.0.0.1:7816). A quiet terminal is normal. Closing it ends the tunnel while the server continues collecting rates.

### Use your own domain

1. Point the DNS A record at your VPS. If you also have an AAAA record, check that it points to the same server. Allow incoming TCP on ports 80 and 443.
2. When the installer asks how to access FXGate, choose **1**. On an existing installation, run `fx` and choose **8 → 1**. On older panels, upgrade with **2** first.
3. Enter just the domain, such as `fx.example.com`. The panel checks DNS and conflicting sites, waits for a certificate and tests the HTTPS endpoint. Open the URL once verification succeeds.

| Server setup | What the panel does |
| --- | --- |
| No Caddy, ports 80 and 443 free | Option 1 installs Caddy from the system APT or DNF repositories if the package is available |
| Standard system Caddy | Adds a site to `/etc/caddy/Caddyfile` and reuses `caddy.service`. Choosing 1 on a stopped service starts and enables it |
| Dedicated Azure Caddy, occupied ports or a custom proxy | Leaves the existing service alone. Choose 2 for the upstream address and use your existing proxy tools. For multiple sites on a server with a dedicated Azure instance, use a shared reverse proxy |

Caddy manages certificate renewal. HTTPS verification takes up to about two minutes. On failure the panel attempts to restore the previous configuration. Use **7** for FXGate logs and `sudo journalctl -u caddy -n 60 --no-pager` for Caddy logs. Choose **8 → 3** to remove only the FXGate-managed site. Uninstalling FXGate leaves the system Caddy package and other sites in place.

> FXGate has no built-in sign-in. A public reverse proxy exposes the board, monitoring reports and CSV downloads. For private use, keep the SSH tunnel or restrict access at the proxy.

## Get an API key

Skip this if you only need conversions. To compare Wise with a second market estimate, connect Twelve Data.

1. [Create a Twelve Data account](https://twelvedata.com/register) or sign in.
2. Open [API Keys](https://twelvedata.com/account/api-keys) and copy your key. Keep it out of chats, screenshots and GitHub.
3. Paste it at the first installation prompt. If already installed, type `fx` and choose **9 → 1**. Press Enter after pasting. The terminal hides the key as you type.
4. Wait for the next collection cycle, up to about 15 minutes. In **Data quality → Sources**, expand **Twelve Data**. Check that the last successful request was after you saved the key. Open **Market** to see matched observations.

Saving a key does not validate it. If collection fails, choose **7** to check the logs, then check your key, quota and connectivity. If both sources succeed but no comparison appears, their timestamps may be too far apart. FXGate requests eight pairs per cycle and budgets up to 768 credits per day. Other applications using the same key consume additional credits.

Linux stores the key in `/etc/default/fxgate` with mode `600`. Changing it restarts an active service. Choose **9 → 2** to remove it. On Windows, create `fxgate.env` beside the executable, add `TWELVE_DATA_KEY=your-key`, then stop and reopen FXGate. Keep this file private.

## Management menu

Run `fx` or `FX`. If the shortcut is missing from your PATH, run `sudo /usr/local/bin/fxgatectl`.

| Number | Action | Direct command |
| --- | --- | --- |
| 1 | Install and start | Run the installer above |
| 2 | Upgrade to the latest stable release | `fx upgrade` |
| 3 | Start | `fx start` |
| 4 | Stop | `fx stop` |
| 5 | Restart | `fx restart` |
| 6 | View status and address | `fx status` |
| 7 | Show the last 60 log entries | `fx logs` |
| 8 | Install or reuse Caddy for HTTPS | `fx caddy` |
| 9 | Add, replace or remove an API key | `fx api` |
| 10 | Uninstall and keep your data | `fx uninstall` |
| 11 | Remove the application and its data | `fx purge` |
| 0 | Exit the menu and leave the service running | |

## Upgrade or uninstall

**Choose 2 to upgrade.** The installer fetches the latest release and skips a restart if you are already up to date. It keeps your database, settings and domain. An active service restarts briefly. A stopped service stays stopped. If startup fails, the installer attempts to restore the previous files and service state. Back up important data first, as database changes are not rolled back.

**Choose 10 if you plan to reinstall.** The database under `/var/lib/fxgate` and the configuration in `/etc/default/fxgate` remain in place. Run the installation command again when you are ready.

**Choose 11 for full removal.** Type `DELETE` to remove the service, binaries, shortcuts, keys and local data, including systemd's private state directory. Both options remove the FXGate-managed Caddy block. Other sites, Caddy itself, system logs and files you exported are left alone.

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
