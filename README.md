# FXGate

**简体中文** · [English](README.en.md)　|　[安装](#安装) · [打开看板](#打开看板) · [申请密钥](#申请密钥) · [升级与卸载](#升级与卸载)

一块会翻牌的汇率看板。输入 10,000 港币，看看能换多少人民币。想对比不同机构的报价，点金额下方的 **Wise**，就能切换到银行牌价或央行参考价。

**已经装好了？** 在服务器输入 `fx`。找访问地址选 **6**，升级选 **2**，设置域名选 **8**，申请或更换密钥选 **9**。

## 安装

### Linux VPS

用 SSH 登录服务器，复制下面一行到 **Bash**，回车后选 **1**。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/shinkumiyo/FXGate/main/setup.sh)
```

服务器只有 wget？用这一行就行。

```bash
bash <(wget -qO- https://raw.githubusercontent.com/shinkumiyo/FXGate/main/setup.sh)
```

支持使用 systemd 的 x86_64 和 ARM64 Linux。需要 root 或 sudo，以及 Bash、tar、gzip、sha256sum 和 flock。脚本会识别架构、下载对应的 [正式版](https://github.com/shinkumiyo/FXGate/releases/latest)、核对 SHA-256，然后启动服务并设置开机启动。

- **还没有 API Key？** 直接回车。默认 11 个来源不需要注册。
- **还没有域名？** 直接回车。稍后登录服务器，输入 `fx` 选 **8**，随时可以补配。
- **还在用旧版菜单？** 重新运行上面的命令，选 **2**。以后输入 `fx` 就是新版面板。

### Windows

下载 [FXGate-Windows.zip](https://github.com/shinkumiyo/FXGate/releases/latest/download/FXGate-Windows.zip)，解压后双击 `open.cmd`。要停止服务时双击 `stop.cmd`。这个版本适用于 Windows x86_64。

## 打开看板

安装后，选 **6** 查看地址。默认的 `127.0.0.1` 指向运行 FXGate 的机器。如果你装在 VPS 上，想先自己试用，在**自己的电脑**上打开另一个终端，替换用户名和服务器地址后运行

```sh
ssh -N -L 7816:127.0.0.1:7816 user@your-server
```

保持终端打开，然后访问 [http://127.0.0.1:7816](http://127.0.0.1:7816)。终端没有输出是正常的。关闭这个窗口会断开隧道，服务器仍会继续采集。

### 想用域名访问？

1. 在 DNS 服务商处把域名指向 VPS。检查 A 记录，如果有 AAAA 记录，也要指向这台服务器。放行 TCP 80 和 443。
2. 首次安装时，在“如何访问 FXGate”选 **1**。已装好的用户输入 `fx`，选 **8 → 1**。旧版面板先选 **2** 升级。
3. 只输入域名，例如 `fx.example.com`。面板会检查 DNS 和站点冲突，等待证书并验证 HTTPS。看到“已验证”后，直接打开显示的网址。

| 服务器现状 | 面板会怎么做 |
| --- | --- |
| 没装 Caddy，80 和 443 空闲 | 选 1 后从系统 APT 或 DNF 软件源安装 Caddy。软件源需提供该包 |
| 已有标准的系统 Caddy | 复用 `caddy.service` 和 `/etc/caddy/Caddyfile`，添加独立站点。若原服务已停，选 1 将启动并启用它 |
| Azure 专用 Caddy、其他代理占用端口，或配置路径特殊 | 不接管已有服务。选 2 查看转发目标，使用原有代理管理工具配置。Azure 专用实例不适合手动追加站点，同机多站点建议改用共享反代 |

证书由 Caddy 自动管理。验证最长约两分钟。若未通过，面板会尝试恢复原配置。选 **7** 查看 FXGate 日志，Caddy 日志用 `sudo journalctl -u caddy -n 60 --no-pager`。选 **8 → 3** 只解绑由 FXGate 管理的域名。卸载保留系统 Caddy 软件包及其他站点。

> FXGate 没有内置登录。公开反代后，其他人也能看到看板、监测报告和 CSV。仅供自己使用时，建议使用 SSH 隧道或在代理层限制访问。

## 申请密钥

只查汇率可以跳过这一节。如果想知道 Wise 和另一家市场报价相差多少，可以接入 Twelve Data。

1. [注册 Twelve Data](https://twelvedata.com/register)。已经有账号就直接登录。
2. 打开 [API Keys](https://twelvedata.com/account/api-keys)，复制自己的 API Key。请勿把密钥发到聊天、截图或 GitHub。
3. 首次安装时直接粘贴到密钥提示处。已经装好就输入 `fx`，选 **9 → 1**。粘贴后按回车，输入时屏幕不会显示字符。
4. 等下一轮采集，最多约 15 分钟。打开网页底部 **数据质量 → 来源状态**，展开 **Twelve Data**，确认最近成功时间在保存密钥之后。再去 **市场偏差** 看可比样本。

仅保存密钥时还没有验证。采集失败可以选 **7** 看日志，检查密钥、账户额度或网络。两家都成功却没有偏差值，通常是报价时间没有对齐。每轮请求 8 个币对，本程序按每天最多 768 个额度控制请求，其他程序共用密钥时会另外消耗额度。

Linux 的密钥保存在 `/etc/default/fxgate`，文件权限为 `600`。修改后会重启正在运行的服务。选 **9 → 2** 可清除。Windows 用户在程序旁新建 `fxgate.env`，写入一行 `TWELVE_DATA_KEY=你的密钥`，再停止并重新启动程序。请勿分享配置文件。

## 管理面板

输入 `fx` 或 `FX` 打开面板。找不到命令时，运行 `sudo /usr/local/bin/fxgatectl`。

| 数字 | 操作 | 直接命令 |
| --- | --- | --- |
| 1 | 安装并启动 | 首次运行安装命令 |
| 2 | 升级到最新正式版 | `fx upgrade` |
| 3 | 启动 | `fx start` |
| 4 | 停止 | `fx stop` |
| 5 | 重启 | `fx restart` |
| 6 | 查看状态和地址 | `fx status` |
| 7 | 查看最近 60 条日志 | `fx logs` |
| 8 | 自动安装或复用 Caddy、配置 HTTPS | `fx caddy` |
| 9 | 设置、更换或清除 API 密钥 | `fx api` |
| 10 | 卸载并保留数据 | `fx uninstall` |
| 11 | 彻底卸载 | `fx purge` |
| 0 | 退出面板，服务继续运行 | |

## 升级与卸载

**升级选 2。** 自动获取最新版，版本相同就不重启。升级保留数据库、配置与域名。正在运行的服务会短暂停机，已停止的服务保持停止。若新版启动失败，脚本会尝试恢复旧程序及服务状态。数据库变更不会自动回滚，重要记录请提前备份。

**准备重装选 10。** 保留 `/var/lib/fxgate` 下的数据库和 `/etc/default/fxgate` 中的配置。稍后再执行安装命令即可重新使用。

**不再使用选 11。** 输入 `DELETE` 才会删除服务、程序、快捷命令、密钥和本地数据，包括 systemd 的私有状态目录。两种卸载都会移除 FXGate 管理的 Caddy 区块。其他站点、Caddy 本身、系统日志与自行导出的文件都会保留。

## 报价说明

| 类型 | 来源 | 用途 |
| --- | --- | --- |
| 市场估价 | Wise、Twelve Data（可选） | 货币换算与同期偏差统计 |
| 官方参考价 | 欧洲央行、中国外汇交易中心、加拿大央行、澳洲联储、美联储 H.10 | 按共同数据日核对 |
| 聚合参考价 | Frankfurter | 日参考价与历史走势 |
| 银行牌价 | 中国银行、招商银行、中银香港、汇丰香港 | 按客户卖出原币、买入目标币的方向估算 |

无需密钥即可启用 11 个来源。首次采集前可能显示内置快照。Wise 按美元基准交叉折算，所示金额未扣汇款费。实际成交条件和到账金额以机构确认为准。公开展示或再分发数据前，请核对各来源的授权条款。

美联储 H.10 按周发布，服务每 12 小时检查一次。央行和银行的发布时间不同。市场估价超过 15 分钟、银行牌价超过 24 小时、日参考价超过 4 天时显示时间提示。这些提示未单独处理各市场的节假日。

## 监测

关闭页面后服务器每 15 分钟继续采集。首次打开时若看到“快照”，请稍等首轮采集完成。服务默认使用 `/var/lib/fxgate/data/fxgate.db`，可通过 `FX_BANK=off` 关闭银行采集。请仅运行一个实例读写同一数据库。

监测 USD/CNY、HKD/CNY、USD/HKD、EUR/USD 和 USD/JPY。采样明细滚动保存 168 小时，连续运行一周最多 672 轮。各来源的日线另行保存。停机期间不补造记录。

配置 `TWELVE_DATA_KEY` 后，系统按 `|Wise / Twelve Data − 1| × 100%` 统计同期偏差。两家需同轮成功，报价时间差不超过 5 分钟，采集时最早报价不超过 15 分钟。指标用于排查，不会自动切换当前来源。

| 路径 | 说明 |
| --- | --- |
| `/health` | HTTP 服务存活检查 |
| `/ready` | 默认 Wise HKD/CNY 估价新鲜且已发布时返回 200，其他情况返回 503。请勿用此项自动重启进程 |
| `/api/board` | 当前看板及历史数据 |
| `/api/monitor` | 近 7 天监测摘要 |
| `/api/monitor.csv` | 逐轮导出，时间采用 UTC+8 |

## 从源码构建

需要 Go 1.24 或更新版本、Node.js 24 和 pnpm 11。先构建前端，随后 Go 会把前端资源嵌入程序。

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

`-offline` 跳过网络采集。`-refresh` 尝试采集一轮后退出，仍遵守 15 分钟间隔。

第三方依赖与字体声明见 [NOTICE.txt](NOTICE.txt)。
