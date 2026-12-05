# 复现清单与 Agent 交接（2026-12-04 TUN 模式）

> 这份文档回答一个问题：**把 2026-12-04 的 TUN 方案交给另一个 agent，能不能复现？**
>
> 结论：**不能只丢一份实操记录就自动复现。** 在「同一基础环境 + 有一个可用的台湾代理节点 + 用户提供密钥/密码/授权」的前提下，有经验的 agent 按顺序执行、逐项验收，复现概率较高；跨版本、跨代理客户端、从零全自动完成，不保证。

---

## 1. 可复现边界

### 可以保证

- 在已经按主手册完成 UTM macOS VM、SSH、relay、pf 锚点的基础上，按本清单和实操记录切换为 TUN 全流量 + DoH。
- 用 `scripts/verify-vm-egress.sh` 检查「VM 无显式代理、DNS 走 DoH、出口为台湾、Claude 可用」。
- 在相同版本、相同节点、相同网络路径下，得到与 2026-12-04 记录一致的结果。

### 不能保证

- 只给《实操记录》而不给主手册：无法从零创建 UTM VM、pf、relay、SSH 用户。
- 没有可用的台湾代理节点：出口不会是台湾；拿不到 `loc=TW`。
- 不提供 DeepSeek API key、VM/宿主管理员密码：关键步骤无法完成，agent 必须暂停。
- 代理客户端不是 v2rayN，或 `config.json` 路径/outbound tag 不同：生成专用 xray 的命令需要改写。
- 安装的 sing-box 不是 1.14.7：1.15+ 的 HTTP outbound `version`、DNS、TUN 字段有变化，配置可能校验失败。
- 目标机 macOS/UTM/Claude Code 版本差异较大：pf、LaunchDaemon、原生 Claude Code、sing-box TUN 行为可能不同。
- 目标网站/代理 IP 的风控、IP 纯净度、账号策略：本方案不保证不被识别或不被限制。

---

## 2. 最小前置条件

| 条件 | 说明 |
|---|---|
| Apple Silicon Mac | 本机为 Mac mini M4，macOS 27.0.1；其他 Apple Silicon 可尝试，但参数需重测 |
| UTM + macOS VM | UTM 5.0.8；客户机 macOS 27.2.1，用户 `claude`，已开 Remote Login |
| 基础隔离 | 主手册第 1–5 阶段已完成：SSH key、relay `192.168.64.1:10808`、pf 锚点 `com.apple/100.claude-vm` |
| 代理节点 | v2rayN + xray 正在运行，当前节点能访问外网；**节点出口必须是台湾** |
| Claude Code | VM 内已安装原生 Claude Code（本机 2.1.330，`~/.local/bin/claude`） |
| DeepSeek | 一个可用的 DeepSeek API key（由用户提供，不写入仓库） |
| 管理员权限 | 宿主和 VM 的 sudo/管理员密码由用户在执行时输入 |
| 可选 | 宿主 Chrome（用于复制 app 本体）；需要时才做 |

基础环境中的 `192.168.64.0/24`、`192.168.64.1`、`192.168.64.2` 是本机实测示例；换机器/换 UTM 后端必须重新测量。

---

## 3. 读文档顺序（给 agent 的硬性顺序）

1. **主手册** `Claude-Code-隔离环境-操作手册-macOS虚拟机版.md`
   - 先读 `0.1` 节和全文；
   - 按第 1–5 阶段完成 UTM VM、客户机、relay、pf；
   - 第 6 阶段安装 Claude Code（不要求登录 Anthropic）。
2. **实操记录** `实操记录-2026-12-04-独立出口与TUN.md`
   - 第 3 节：区域/时区/字体/输入法；
   - 第 4 节：DeepSeek 配置；
   - 第 7–8 节：专用 xray + TUN + DoH；
   - 第 9–10 节：验收与回滚。
3. **本清单**：在执行前后逐项核对。
4. **脚本**：`scripts/verify-vm-egress.sh`、`scripts/rollback-vm-egress.sh`、`scripts/rollback-host-relay.sh`。

> 主手册第 3.4 节的 DNS、第 4 节的显式代理和第 8 节的部分说明，在 TUN 模式下**只作为回退路径**。不要在 TUN 已启用后又把显式代理设回去；两者不要同时作为最终状态。

---

## 4. 必须由用户完成的步骤

agent 不能替用户完成，遇到就暂停：

- UTM 新建 VM、macOS 安装、Setup Assistant、客户机创建 `claude` 用户、开启远程登录。
- 宿主管理员密码（GUI 授权或 `sudo`）和 VM 管理员密码。
- DeepSeek API key 的提供；不要把 key 写进文档/仓库/聊天记录。
- 在 v2rayN 里选择/切换台湾节点；确认订阅和节点可用。
- 决定是否迁移 Chrome 个人配置（书签/密码/Cookie）；本次只迁 app 本体。
- 是否把宿主专用 xray 迁移为系统 LaunchDaemon（需要宿主 root）。
- 是否接受「TUN 拒绝 UDP，QUIC/游戏等不可用」的取舍。

---

## 5. 版本与节点检查

执行前记录版本，任何一项不同都要先评估：

```bash
# 宿主
sw_vers
uname -m
/Applications/UTM.app/Contents/MacOS/utmctl list
"/Applications/v2rayN.app/Contents/MacOS/v2rayN" --version 2>/dev/null || true
"$HOME/Library/Application Support/v2rayN/bin/xray/xray" -version
lsof -nP -iTCP:10808 -sTCP:LISTEN

# VM
ssh -i ~/.ssh/id_ed25519_claude_vm claude@192.168.64.2 '
  sw_vers
  uname -m
  claude --version
  /usr/local/bin/sing-box version 2>/dev/null || true
'
```

本记录实测版本：

| 组件 | 版本 |
|---|---|
| 宿主 macOS | 27.0.1 |
| UTM | 5.0.8 |
| 客户机 macOS | 27.2.1 |
| v2rayN / xray | 7.25.6 / 26.10.10 |
| Claude Code | 2.1.330（native, darwin-arm64） |
| sing-box | 1.14.7（darwin-arm64） |
| DeepSeek 模型 | `deepseek-flash[1m]` / `deepseek-flash` |
| Chrome（可选） | 157.0.8103.79 |

**节点检查（生成专用 xray 之前）**：

```bash
# 1) 先用 v2rayN 自己的 10808 确认节点出口是台湾
curl -x http://127.0.0.1:10808 -sS --max-time 20 \
  https://www.cloudflare.com/cdn-cgi/trace | grep -E '^(ip|loc|colo)='
# 期望 loc=TW。不是 TW 就先在 v2rayN 切换台湾节点，不要继续。

# 2) 注意：此时用 10808 查 myip.ipip.net 仍可能显示大陆 IP，
#    因为 v2rayN 的 geoip:cn/geosite:cn 是 direct；这不代表节点不是台湾。
#    生成专用全局 xray（10909）后，再用 10909 查 ipip.net 确认全局出口。

# 3) 确认新节点能做 DoH（VM 的 DNS 走 1.1.1.1）
curl -x http://127.0.0.1:10808 -sS -o /dev/null -w 'HTTP %{http_code}\n' \
  --max-time 20 https://1.1.1.1/dns-query
# HTTP 400 是正常（GET 没有 DNS 查询）；000/timeout 表示节点阻断 DoH，换节点。
```

如果 `10909` 下 `myip.ipip.net` 仍显示大陆，说明节点/服务端对大陆流量有单独路由；换节点或换服务端策略，否则 VM 无法做到全流量台湾。

切换节点后，在宿主运行 `scripts/sync-vm-node.sh`；不要指望 10909 自动跟随。

---

## 6. 路径发现（不要硬编码）

| 变量 | 本机值 | 发现方式 |
|---|---|---|
| v2rayN 配置 | `~/Library/Application Support/v2rayN/binConfigs/config.json` | `find ... -name config.json` |
| 代理 outbound tag | `proxy` | `jq -r '.outbounds[].tag' "$CONFIG"` |
| xray 二进制 | `~/Library/Application Support/v2rayN/bin/xray/xray` | `find ... -type f -name xray` |
| relay 安装路径 | `/usr/local/sbin/claude-vm-proxy-relay.py` | `grep -n '^UPSTREAM_PORT'` |
| relay 上游 | 本次切到 `10909` | `grep -n '^UPSTREAM_PORT'` |
| VM IP / 网关 | `192.168.64.2` / `192.168.64.1` | UTM `utmctl`、`ifconfig bridge100` |
| SSH key | `~/.ssh/id_ed25519_claude_vm` | 基础手册 |

如果 outbound tag 不是 `proxy`，把文档里的 jq 选择条件改成实际 tag；如果 v2rayN 版本/路径不同，先找到当前生成的 `config.json` 再继续。

---

## 7. 执行顺序（检查表）

- [ ] 1. 基础手册第 1–5 阶段完成；SSH、relay、pf 正常。
- [ ] 2. 确认 v2rayN 当前节点 `loc=TW`。
- [ ] 2b. 换节点后运行 `scripts/sync-vm-node.sh`，确认 10909 和 VM 都切到新出口。
- [ ] 3. 区域/时区：`zh_TW`、`Asia/Taipei`、关闭自动时区。
- [ ] 4. 输入法：移除「简体拼音」；字体保持 PingFang TC/Songti TC。
- [ ] 5. Claude Code：安装并写入 DeepSeek `settings.json`（key 由用户提供，600）。
- [ ] 6. 生成专用全局 xray（10909），先用 `curl -x 127.0.0.1:10909 myip.ipip.net` 验证全流量台湾。
- [ ] 7. 把 relay 上游从 10808 切到 10909，备份并重启；VM 显式代理下再验一次。
- [ ] 8. VM 安装 sing-box 1.14.7，写 TUN/DoH 配置，`sing-box check` 通过。
- [ ] 9. 手动启动 sing-box 临时测试；确认 Cloudflare/ipip/ip.sb 都是台湾、DoH 可解析。
- [ ] 10. 安装 sing-box LaunchDaemon；关闭 VM 系统代理；DNS 改 `1.1.1.1`；移除 `.zprofile/.zshrc` 的代理块。
- [ ] 11. 重启 Chrome；运行 `scripts/verify-vm-egress.sh`，全部 PASS。
- [ ] 12. 做一次 VM/宿主重启验收（见第 9 节）。
- [ ] 13. 记录版本、节点、备份路径；不要把 key/密码写进仓库。

---

## 8. 验收与 fail-closed 的正确测试

### 8.1 自动验收

```bash
# 在宿主运行；默认不需要 host root
RUN_CLAUDE=1 scripts/verify-vm-egress.sh
```

脚本会检查：

- 宿主 `127.0.0.1:10909` 专用 xray 正在监听，且 `loc=TW`；
- relay 在 `192.168.64.1:10808` 监听；
- VM 可达；`scutil --proxy` 三个开关为 0；登录 shell 没有 proxy 变量；
- VM DNS 为 `1.1.1.1`；`dig` 可解析；
- `sing-box` 进程和 `utun` 存在；
- VM 内 `curl --noproxy '*'` 到 Cloudflare/ip.sb/ipip 都显示台湾；
- 可选：`RUN_CLAUDE=1` 跑一次 `claude -p "Reply with exactly: OK"`（会消耗少量 token）。

### 8.2 fail-closed 的正确理解

**TUN 启动后，`curl --noproxy '*'` 仍然会被 TUN 接管，不代表「直连」。** 所以不能用它来证明 pf 拦截。

正确测试二选一：

```bash
# 方式 A（动态）：停 sing-box 后测试直连，再恢复
ssh -t -i ~/.ssh/id_ed25519_claude_vm claude@192.168.64.2 '
  sudo launchctl bootout system/local.sing-box
  sleep 1
  curl --noproxy "*" -sS --max-time 8 https://www.cloudflare.com/cdn-cgi/trace; echo "curl_exit=$?"
  sudo launchctl bootstrap system /Library/LaunchDaemons/local.sing-box.plist
  sleep 2
  sudo launchctl kickstart -k system/local.sing-box
'
# 期望 curl 超时/失败（exit != 0），恢复后 VM 网络回来

# 方式 B（静态）：检查宿主 pf 锚点里仍有 fail-closed block
sudo pfctl -a com.apple/100.claude-vm -sr | grep -E 'block drop in quick on bridge100 inet from 192.168.64.0/24 to any'
```

`scripts/verify-vm-egress.sh` 默认只做方式 B 的提示；设置 `RUN_FAILCLOSED=1` 会执行方式 A（会短暂断 VM 网络，需要 VM sudo 密码）。

### 8.3 重启验收

```bash
# 重启 VM（会断 SSH；需要 VM sudo）
ssh -t -i ~/.ssh/id_ed25519_claude_vm claude@192.168.64.2 'sudo shutdown -r now'

# 等 SSH 回来后（宿主侧）
ssh -i ~/.ssh/id_ed25519_claude_vm claude@192.168.64.2 '
  pgrep -fl /usr/local/bin/sing-box
  scutil --proxy
  networksetup -getdnsservers Ethernet
  curl --noproxy "*" -sS https://www.cloudflare.com/cdn-cgi/trace | grep -E "^(ip|loc|colo)="
'
# 期望 sing-box 自动启动、TUN 在、DNS 1.1.1.1、loc=TW

# 宿主重启后
lsof -nP -iTCP:10909 -sTCP:LISTEN   # 用户级 LaunchAgent 需要先登录
lsof -nP -iTCP:10808 -sTCP:LISTEN
# 如果 10909 不在，说明需要登录一次，或按 7.4 迁移系统 LaunchDaemon
```

> **主机重启后的行为**：relay 自动起；10909 需登录；登录后使用上次 sync 的节点，不自动跟随 v2rayN；VM 的 sing-box/TUN/DoH 持久；VM 私网 IP 是 DHCP，可能变化。

---

## 9. 回滚

### 9.1 VM 回到显式代理

```bash
# 宿主：先把脚本传到 VM
scp -i ~/.ssh/id_ed25519_claude_vm scripts/rollback-vm-egress.sh \
  claude@192.168.64.2:/tmp/

# VM：root
sudo GATEWAY=192.168.64.1 RELAY_PORT=10808 \
  bash /tmp/rollback-vm-egress.sh
```

它会：停 `local.sing-box`；恢复 web/secure 代理到 `192.168.64.1:10808`；DNS 改回网关；从最新的 `.zprofile.bak-*` / `.zshrc.bak-*` 恢复 shell 文件。

### 9.2 宿主 relay 回 10808

```bash
# 在宿主，root
sudo bash scripts/rollback-host-relay.sh
```

它会：从最新的 relay `.bak-*` 恢复，或把 `UPSTREAM_PORT` 改回 10808；重启 relay。

> 只跑 9.2 不跑 9.1：VM 的 TUN 仍会经 relay 10808 → v2rayN 分流，国内站点会重新直连；要完整回滚，两个脚本都执行，或先停 sing-box。

---

## 10. Agent 交接提示词（可直接复制）

```text
你是执行 agent。请在 Apple Silicon Mac 上，按以下顺序工作：

1. 先读主手册《Claude-Code-隔离环境-操作手册-macOS虚拟机版》的 0.1 节和全文，完成第 1–5 阶段（UTM macOS VM、客户机、SSH、relay、pf），再读《实操记录-2026-12-04-独立出口与TUN》和《复现清单与Agent交接》。
2. 先做只读检查并汇报：版本、接口/网段/网关、v2rayN 节点出口、现有代理/DNS 状态。不要直接改系统。
3. 先确认 v2rayN 节点出口 loc=TW；不是台湾就先停下来让用户切换节点，不要继续。
4. 涉及宿主/VM 的 sudo、安装 sing-box、写 LaunchDaemon/LaunchAgent、改系统代理/DNS、重启 VM/宿主，先说明并征得用户确认；需要密码/API key 时让用户输入，不要写入文件或聊天记录。
5. 严格固定 sing-box 1.14.7（除非用户明确要求换版本并重新验证配置）；不要用 1.15+ 的字段套 1.14。
6. TUN 启动后，curl --noproxy 不代表直连；fail-closed 要停 sing-box 再测，或检查宿主 pf 锚点。
7. 完成后运行 scripts/verify-vm-egress.sh；不全部 PASS 不得宣称完成。再做一次 VM/宿主重启验收。
8. 不要自动上传/发布；不要把 API key、密码、代理节点凭据写进仓库或日志。
9. 如果复现失败，按文档「已知限制/故障排查」报告，不要跳过验收门。
```

---

## 11. 最常见的失败点

| 现象 | 原因 | 处理 |
|---|---|---|
| 10909 起不来 | 用户级 xray 未启动/端口被占 | `lsof -iTCP:10909`；检查 LaunchAgent 日志 |
| 10909 能起，ipip 显示大陆 | 用了 v2rayN 的 10808 分流，或节点服务端分流 | 必须走 10909 专用全局 xray；换节点 |
| TUN 起来但 DNS 超时 | 把 UDP 53 直接给了 HTTP 出站 | 加 `{"port":53,"action":"hijack-dns"}`；DNS 走 DoH |
| 普通 TCP TLS 失败 | 无条件 `hijack-dns` 把 TCP 也劫持了 | 只匹配 53 端口 |
| ipip/国内 CDN 超时 | TUN 未 sniff，HTTP 出站收到 IP 而不是域名 | 加 `{"action":"sniff"}` |
| 偶发 AAAA 超时 | VM IPv6 关闭，但 DNS 仍返回 AAAA | `dns.strategy=ipv4_only` |
| TLS 握手不稳 | TUN MTU 9000 | 改 1500 |
| 宿主重启后 VM 没网 | 专用 xray 是用户级 LaunchAgent | 登录宿主，或迁移 LaunchDaemon |
| verify 脚本 fail-closed 失败 | 在 TUN 运行时用 `--noproxy` 测直连 | 停 sing-box 再测 |
| sync 后 VM 没网 / DNS 超时 | 节点阻断 DoH 域名，或 10909 重启打断 TUN 连接 | DoH 用 `1.1.1.1`；重跑 sync；必要时 `sudo launchctl kickstart -k system/local.sing-box` |

---

## 12. 相关文件

- `Claude-Code-隔离环境-操作手册-macOS虚拟机版.md`
- `实操记录-2026-12-04-独立出口与TUN.md`
- `scripts/verify-vm-egress.sh`
- `scripts/sync-vm-node.sh`
- `scripts/rollback-vm-egress.sh`
- `scripts/rollback-host-relay.sh`
- `AGENTS.md`
