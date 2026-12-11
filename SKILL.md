---
name: vps-review
description: 评测一台 VPS 的代理适用度(面向中国 MJJ 的代理/中转/落地用途)。拿到机器后跑回程三网线路分级、藏路由(大小包)检测、BGP 上游与 /24 同段黑名单、AI+流媒体解锁、IP 纯净度、国际互联,并给透明的 0–100 评分。用于"测评/评测这台 VPS""跑一下回程/线路""这机器能不能做落地/中转""review this VPS"。不负责选购/补货/找商家(那是另一回事)。
---

# VPS 代理适用度评测

目标:拿到一台机器 → 快速跑完 → 给出可复现、分时段、有判读标准的测评。机器几乎都是**代理用途**,按两种角色评:**线路机/中转**(重去/回程线路、大小包真实性)、**落地机/出口**(重 IP 纯净度/解锁、国际互联)。

目录:`scripts/vps-eval.sh` 一键脚本,`references/workflow.md` 完整流程,`references/writing-style.md` 测评写作规范,`tests/test-merge.sh` 合并与重算的回归测试。

## 一键脚本(主入口)

在被测 VPS 上 root 运行 `scripts/vps-eval.sh`(需 bash ≥4)。它装依赖(nexttrace、backtrace、nping、jq),跑核心测量,出 `score.json` + `report.md` + `raw/`,测完卸载本次装的包(`--keep-tools` 保留)。

```bash
scp scripts/vps-eval.sh root@<VPS>:/root/ && ssh root@<VPS> 'bash /root/vps-eval.sh --role relay --tag pre'
```

选项:`--role relay|exit|both`、`--tag pre|tuned|peak`(时段)、`--provinces sh|core|all`(默认 core=北上广川;另测教育网 + IPv6)、`--cn-anchor cu:<host>`(大小包锚点,默认三网各用上海 zstaticcdn)、`--skip-nq/-unlock/-speed/-backtrace/-neighbors/-ipq`、`--out <dir>`。`--share` 才允许第三方上传(TQ 分享链接、NodeQuality,都会发出完整 IP),默认只在本机采集。
省流量:`--profile speed` 复测时只跑回程线路、藏路由、测速;`--speed-provinces sh` 让 TQ 只测上海三网,测速流量约 1/3(pre/tuned 对照够用,晚高峰结论用默认北上广)。
`--merge <dir>...` 出对比表和晚高峰结论(机器 ID 或评分版本不一致先报警);`--rescore <dir>...` 按当前评分规则重算,写 `score.s5.json`;`--longflow <秒>` 开 iperf3 服务端做家宽端长流;`--selftest` 跑夹具(需 bash ≥4,macOS 自带 bash 只能做语法检查)。
`report.md` 顶部「摘要」列线路、得分、最差节点、缺测、需复核项和流量,先看它。

## 评分模型

**线路机(relay)**:电信/联通/移动分别打分 = 晚高峰回程速度 50% + 线路等级 30% + 回程重传 10% + 去程速度 10%。
- 速度对数刻度:50 Mbps=40,100=60,200=80,≥400=100;重传 <0.1%=100,<1=80,<2=60,<5=30。
- 线路等级按北上广川平均,借他网跨境 -10。藏路由按运营商分别判定,哪网发现扣哪网 20。
- 可用性红线看该网最差节点:回程 <50 Mbps 或重传 ≥5% 封顶 40;<100 Mbps 或 ≥2% 封顶 60。不设总封顶。
- 测速覆盖:每网预期节点数 = 测速省份数(默认北京/上海/广东 3 个),`failed`(回程或去程)按 0 Mbps 计,缺数不计。某网无测速时只发线路等级、不出分;三网有缺测时不出三网平均;每网少于 3 个节点时不参与跨机排名。
- 分数可复算:`score.json` 的 `facts` 存原始事实,分数由同一个评分函数从 `facts` 算出;另记评分版本(当前 s5)、脚本与外部脚本哈希、匿名机器 ID、北京时间与窗口、流量。规则更新后跑 `--rescore`,旧文写“原评 53,按 s4 规则为 40”。m3 及更早的记录没有 `facts`,重算会把 failed 节点当缺数,结果偏高,脚本会提示。

**落地机 / 均衡(exit / both)**:只有四个维度计分,名义权重如下;缺数据的维度剔除后归一,报告和 `score.json` 写出实际权重。IP 质量与性能只报不计分。

| 维度 | exit | both |
|---|---|---|
| 回程线路(跨境等级 70% + TQ 回程速度 30%,与 relay 同一对数刻度,failed 记 0) | 15 | 35 |
| 真实性(三网最低) | 10 | 25 |
| 国际互联(只计 CDN/任播目标,GitHub、Telegram 只报) | 35 | 20 |
| 解锁(完整 1、部分 0.5、失败不计入分母) | 40 | 20 |

## 必须记住的非显然规则

- **GIA vs GT 看跳序**:202.97 在 59.43 之前 → GT;首个 202.97 的前一跳是 59.43.244/245/246(或标 `CN2->163`)→ GT;之前有 `I-C` 段 59.43 或 ≥2 跳 59.43 → GIA(省内末段 202.97 仍是 GIA);只有 1 跳 59.43 就接 202.97 → GT(待核)。nexttrace 把境外 59.43 也标成“中国”,别用地理字段。CTGNet = AS23764。
- **检测必须用显示完整 IP 的工具**:NQ 藏 IP 后两段,看不到 59.43.245,会把 GT 标成 GIA。脚本用 nexttrace 主判 + backtrace 交叉,分歧打 ⚠。
- **藏路由用 TCP 大小包,不用 ICMP**;锚点别用 `www.baidu.com`(境外常解析到海外节点)。带负载 SYN 被防火墙整档丢弃时标 NA,不扣分。TQ 的“回程延迟”是 TLS 握手耗时折半,和锚点 SYN RTT 不同端点,差异只作提示;握手后劣化要用 `--longflow` 同端点长流比建连 RTT 与流内 RTT。
- **解锁**:Netflix `Originals Only` 是部分解锁;Failed/Unknown 不算解锁。脚本另用 curl 复核 Netflix/Claude/ChatGPT,复核只能确认或降级,主检未知时复核“可达”不计分。DNS 解锁看系统解析与 1.1.1.1 的 IP 无交集且起源 ASN 不同。xykt、netflix-verify 仍手工交叉。
- **测速前查调优**:长 RTT 下 `tcp_wmem` 上限 4 MB 会把单线程卡在约 100 Mbps。评测写调优前值与调优后值。单核机队列用 fq 不用 cake。
- **TQ 要 `TERM` + 伪终端**,脚本已用 `TERM=xterm script -qfc` 包一层。Ookla 国内节点已对境外下线。
- **分时段**:调优效果用同一时段的 pre/tuned 前后对照;晚高峰稳定性固定配置后白天、晚高峰各跑一次。晚高峰按测速开始的北京时间判定,只认 20:00–23:00,`--tag peak` 只是标签,窗外的记录不参与晚高峰结论。结论分三级:这晚触线 / 多晚重复触线(这两级 `--merge` 自动出)/ 已定位拥塞点(要逐跳证据)。
- **测速前本机流量** >5 Mbps 时速度偏低(代理等服务在跑),停掉后重测。
- **去程**只能在国内三网宽带跑 `nexttrace -T -p 22 <IP>`,结果存 `raw/route-fwd-*.txt`。
- **nq/质检 nodata = 数据源 API 限流/封禁**,隔几分钟重测或换源。
- **IP 只写到 C 段**:`report.md`、`score.json` 已打码;`raw/` 是完整原始输出,公开前自己打码。

## 写报告的文风

结论先行、按运营商×方向拆、点名短板、晚高峰单列、差值只加粗不用彩点、禁用方法说明和防御性语句——写测评正文前读 [references/writing-style.md](references/writing-style.md)。

## 完整流程与判读

商家尽调、去程、多时段合并、BGP 与同段黑名单、解锁交叉、常见坑、插图规范——读 [references/workflow.md](references/workflow.md)。
