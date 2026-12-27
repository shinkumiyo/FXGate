# FXGate

轻量级汇率换算器，采用机械翻牌显示，支持中文和英文。Go 程序内嵌网页，使用 SQLite 保存报价和采集记录。

- 输入持有金额或目标金额，切换币种、报价来源和自选列表。
- 默认使用 Wise 美元交叉估价。可以对照央行参考价及四家银行的买卖价。
- 服务端每 15 分钟采集一次，关闭网页后继续运行。来源的实际报价时间单独显示。
- 在「数据质量」查看采集成功率、延迟、同日参考价和市场偏差，支持导出最近 7 天的 CSV。

## 下载与运行

在仓库的 **Releases** 中选择同一版本下对应平台的附件。

| 平台 | 文件 | 要求 |
| --- | --- | --- |
| Linux VPS | `FXGate-VPS-r2.tar.gz` | systemd，x86_64 或 ARM64 |
| Windows | `FXGate-Windows.zip` | x86_64 |

下载后可用 Release 附带的 `SHA256SUMS` 核对压缩包。GitHub 自动生成的 Source code 压缩包用于自行构建。

### Linux

在下载目录运行以下命令。安装脚本会识别 CPU 架构，核对包内校验值，安装并启用系统服务。

```sh
tar -xzf FXGate-VPS-r2.tar.gz
cd FXGate-monitor-r2
sudo sh setup.sh install
curl -fsS http://127.0.0.1:7816/health
```

Twelve Data 密钥与 Caddy 域名均可留空。升级前请备份数据库目录和服务配置。安装程序会更新服务文件和命令行工具。已配置反向代理时可以跳过 Caddy 设置。

| 命令 | 作用 |
| --- | --- |
| `sudo fx` | 打开管理菜单 |
| `sudo fx status` | 查看服务状态 |
| `sudo fx logs` | 查看服务日志 |
| `sudo fx restart` | 重启服务 |
| `sudo fx api` | 配置可选的 Twelve Data 密钥 |
| `sudo fx caddy` | 配置 Caddy 反向代理 |

服务默认监听 `127.0.0.1:7816`。默认数据库为 `/var/lib/fxgate/data/fxgate.db`，配置文件为 `/etc/default/fxgate`。配置 `FX_BANK=off` 可以停用银行采集。只运行一个实例读写同一数据库。

**访问控制**　应用没有内置登录。通过公网反向代理提供服务时，网页、监测接口和 CSV 都可能对外可见。内测建议使用 SSH 隧道或在代理层限制访问。

### Windows

解压后运行 `open.cmd`，访问 [本地看板](http://127.0.0.1:7816/)。运行 `stop.cmd` 停止服务。配置文件 `fxgate.env`、日志和 `data/` 会留在本机，请勿上传。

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
