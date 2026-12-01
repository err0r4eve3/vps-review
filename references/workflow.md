# VPS 评测 Workflow(面向代理用途)

> 定位:拿到一台机器后,按本流程快速跑完,产出一份可复现、分时段、有判读标准的测评。
> 读者:中国 MJJ,机器**几乎都是代理用途**,因此只分两种角色,不评测建站(建站机贵且非主流需求)。
> 风格参考 [MeowVPS](https://meowvps.com/):按用途测、查商家底细、读 TOS、发布后修订。

---

## 0. 机器角色决定测什么

| 角色 | 它在链路里的位置 | 核心看 | 次要 |
|---|---|---|---|
| **线路机 / 中转** | 国内 → VPS(入口/中转) | **去程+回程三网质量**、大小包一致性(防藏路由)、稳定性 | 性能 |
| **落地机 / 出口** | VPS → 目标站(Netflix/AI) | **IP 纯净度 / 解锁**、**国际互联质量**(上游/peer/到各地延迟) | 回程 |
| **家宽落地** | 住宅 IP 出口 | 原生 IP、解锁广度、IP 不被风控 | 稳定性、限速 |

一台机器可能两用:两套都测,结论分开给。

---

## 0.6 优质测评参考范式(社区标准,非软文)

对标真实社区测评(NodeSeek 测评版 / LowEndTalk),不照抄 SEO 软文站。

**一篇合格 NodeSeek 测评的骨架**(参考 [post-1015626](https://www.nodeseek.com/post-1015626-1)):网络质量 → 回程路由 → NodeQuality 链接 → **IPv4 回程 / IPv4 大包回程 / IPv6 回程 / 教育网回程** → 国际互联 → 单线程测速 → IP 质量(xykt)。

**优质 vs 软文的判别**:
| 优质 | 软文/SEO |
|---|---|
| 保存完整原始输出，公开脱敏节选 | 藏 IP、只给结论图 |
| 分时段、多日复测 | 单次峰值 |
| 对照标称值、点名短板 | 永远跑满、只夸 |
| 无 AFF 或明示 AFF | 满屏推广链接、跑路机也吹 |

**参考源**:NodeSeek [测评版](https://www.nodeseek.com/categories/review)(活跃作者 fule123、MingReal、Ronova、可可蛋奶、yypc168);英文 [LowEndTalk](https://lowendtalk.com/)(惯例=贴完整 YABS、长期复测、对照标称、识别水军);[MeowVPS](https://meowvps.com/)。

## 1. 商家与套餐背景(MeowVPS 式尽调)

动手测之前先查,避免测了个要跑路的:

- 商家来历:成立时间、NodeSeek/LET 口碑、历史跑路/超售信号
- **读 TOS**:流量计费(单向/双向)、限速规则、是否禁 BT/PCDN、退款政策。实际申请过退款时，分别记录申请、批准和到账日期；尚在等待就写最后核对日期。
- 样机来源写自购、商家送测或借测。记录实际测试的 SKU、地区、购买或交付日期；同系列其他套餐另列。脚本可传 `--sample-source purchased|vendor|loan`，省略时标为未记录。正文另注明推广链接和循环折扣条件。
- 将商家测试 IP 与交付样机的脱敏网段、ASN 并列。有线路承诺时，用同一家宽对照去程，并注明回程取自哪台机器。只有 LG 数据时，把结论限定在该测试点。
- 分列物理机房（注明来源）、出口 IP 的定位库结果、IPv4/IPv6 入站能力。套餐提供 NAT 映射或 WARP 出站时写清用途；声称可入站时，从对应地址族的外部网络连接样机上已知可用的测试服务，注明协议、端口和结果。
- 套餐规格:CPU 型号、内存是否独享、硬盘类型、流量、带宽标称、虚拟化(KVM/LXC)
- 价格拆解:**流量单价 $/TB**(按月配额折算,注明单/双向计费与超量策略);翻墙机不按每核每月算
- 库存与补货:是否长期有货(查补货监控或商家库存页)

---

## 2. 一键基线:NodeQuality(nq)

`nq` 用 chroot 沙箱(BenchOS)跑,**无痕、测完自动清理**,聚合 yabs + IPQuality + NetQuality + 融合怪,采用 xykt 口径,自动导出 markdown + 截图,生成分享链接 `nodequality.com/r/<id>`。约 5 分钟。

```bash
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://run.NodeQuality.com)
```

**这步拿到**:CPU(GB6 单核/多核)、内存、磁盘 4K IOPS、基础 IP 质量、基础三网回程、分享链接。
**作为基线**,后面 3–6 步是针对代理用途的**深挖和交叉验证**(nq 的回程和解锁都只能当初筛,不是定论)。

---

## 3. 去程 / 回程线路质量 ⭐(线路机核心)

分 **去程**(国内 → VPS)和 **回程**(VPS → 国内)两个方向,各测三网。回程是重点,很多商家去程好、回程普通。

### 3.1 回程逐跳(从 VPS 上跑)

用 NextTrace,分别 traceroute 到国内三网骨干:

```bash
curl --proto '=https' --proto-redir '=https' -fsSL https://nxtrace.org/nt | bash
# 电信 广州 / 上海 / 北京
nexttrace 219.141.136.12   # 北京联通
nexttrace 120.80.142.6     # 广州电信示例
```

| 线路 | 判定特征 | 等级 |
|---|---|---|
| 电信 CN2 GIA | 跨境段由 **59.43**(AS4809)承载;省内末段的 202.97 不影响 | 顶级 |
| 电信 CN2 GT | **202.97 在 59.43 之前**,或 **59.43.244/245/246 直接接 202.97** | 良好 |
| 电信 CTGNet | AS23764(可能降级成 GT,同样看 59.43/202.97 跳序) | 优质 |
| 电信 163 | 只有 **202.97**(AS4134)、无 59.43 | 普通 |
| 联通 9929 | AS9929 | 顶级 |
| 联通 CUG | AS10099 | 优质 |
| 联通 4837 | AS4837 | 普通 |
| 移动 CMIN2 | AS58807 | 优质 |
| 移动 CMI | AS58453 | 普通 |

> **GIA vs GT 硬判据**(NodeSeek [post-754155](https://www.nodeseek.com/post-754155-1) YakaMiraris):唯一直接标准是看 **`59.43.245.*`**(CN2↔163 汇聚衔接节点,nexttrace 标 `CN2->163`,在汇聚层之外)**有没有直接接 `202.97`(163骨干)**。跨境段由 CN2(59.43)承载=GIA、由 163(202.97)承载=GT;**即便有多跳 59.43,只要进境内第一个 59.43 就交给 4134,就是 GT**。
>
> 工程判据(看跳序,不看是否出现):**跨境段由 CN2(59.43)承载 = GIA**——进境内第一个电信骨干跳是 59.43,省内末段再切 202.97(尤其无 CN2 节点的省份就近从北上广接入)**仍是 GIA**;**202.97 出现在 59.43 之前(跨境走 163)= GT**。即比较首个 `59.43` 与首个 `202.97` 的跳序:59.43 在前→GIA,202.97 在前→GT;全程无 59.43→163。用 `202.97.` IP 前缀,**别用 AS4134**(目标本身常在 AS4134,会误判)。
>
> ⚠ 反例教训:搬瓦工 MegaBox PRO 到四川/广东,59.43(跨境 CN2)在前、202.97(省内)在后,是 **GIA**;若只看"是否出现 202.97"会误判成 GT。
>
> ⚠ **检测必须用显示完整 IP 的工具**:**NQ 脚本藏了 IP 后两段 → 看不到 `59.43.245.*` → 会把 CN2GT 误标成 CN2GIA**(作者点名)。nexttrace 显示完整 IP,可信;本脚本已用 nexttrace 主判 + backtrace 交叉,分歧自动打 ⚠ 提示人工看完整路由。到北京电信 AS23724 的路由基本都是 GT,检测用非 23724 目标更准。

> 脚本 `ct_cross` 的判定顺序:202.97 在 59.43 之前 → GT;首个 202.97 的前一个应答跳是 59.43.244/245/246 或标 `CN2->163` → GT;之前有 `I-C` 段 59.43 或 ≥2 跳 59.43 → GIA;只有 1 跳 59.43 就接 202.97 → GT(待核)。nexttrace 把境外 59.43 也标成“中国”,地理字段不可用。GT 分支目前只有按规则构造的夹具,真机 GT 样本待补。

### 3.2 去程(从国内看 VPS)

去程只能从国内测,脚本跑完会在终端打印命令。电信、联通、移动宽带各跑一条:

```bash
nexttrace -T -p 22 <VPS_IP>      # TCP 模式,端口用机器开放的端口
```

结果存进本次输出目录的 `raw/route-fwd-ct.txt` / `-cu` / `-cm`,按 3.1 同一套规则定级。手边没有三网宽带时用 ITDOG 等在线 TCP 路由追踪,注明来源。

### 3.3 判读与多时段合并
- 去 + 回分别定级,取**较差**的一边作为线路结论
- **晚高峰(20:00–23:00)复测**:线路结论以晚高峰为准
- 两种对照分开做,一次只改一个变量:
  - **调优效果**:同一时段先后跑 `pre`、`tuned`(相隔几分钟,只改内核参数)。
  - **晚高峰稳定性**:固定调优后配置,白天跑一次,晚高峰跑一次;要写“长期”结论就隔天再跑晚高峰。

```bash
./vps-eval.sh --role relay --tag pre                                    # 商家默认配置,全部段
./vps-eval.sh --role relay --tag tuned --profile speed --speed-provinces sh   # 紧接着调优后,只测上海三网
./vps-eval.sh --role relay --tag peak --profile speed                   # 同一配置,晚高峰,北上广三网
./vps-eval.sh --merge vpseval-*-pre vpseval-*-tuned vpseval-*-peak
```

`--profile speed` 只跑回程线路、藏路由和测速,复测时省掉教育网、IPv6、国际互联、解锁、IP 质量和 BGP,约省 10 分钟。`--speed-provinces sh` 让 TQ 只测上海三网 3 个节点,节点传输流量约为默认的 1/3;TQ 每次另有约 200 MB 的 rootfs 下载,这部分固定。pre/tuned 对照用它就够,晚高峰结论要北上广三地。每网少于 3 个节点时,评分表注明“不参与跨机排名”,`--merge` 遇到测速省份不同会报警。

`--merge` 按时间排序,输出三部分:各次运行的北京时间、窗口、机器 ID、调优配置、测速省份、评分版本、三网得分与流量;各节点在各次的回程速度与重传(列名是“标签@月-日 时:分”);晚高峰结论。合并表列出各次的回程覆盖。多晚触线按机器、采集版本和测速时的内核配置分组，按北京时间日期去重。m5 同时比较收发缓冲区上限。关键字段缺失的记录仅作单次观察。

晚高峰结论由脚本按北京时间判定:只取测速开始时间在 20:00–23:00 的记录,不看 `--tag`。标签含 peak 但时间在窗外时,运行结束会报警,报告摘要标“标签与时段不符”。北京时间用 epoch 加 8 小时算,不依赖机器时区和 tzdata。

**同晚复测**。需要判断某个节点能否重复跑到同一速度时，在同一晚预先选好几个相隔的时刻，保持机器配置、测速省份和方向一致，分别保存运行目录。下例可在选定时刻各运行一次，三次测速均会消耗流量。

```bash
./vps-eval.sh --role relay --profile speed --speed-provinces sh --tag peak-a
./vps-eval.sh --role relay --profile speed --speed-provinces sh --tag peak-b
./vps-eval.sh --role relay --profile speed --speed-provinces sh --tag peak-c
./vps-eval.sh --merge vpseval-*-peak-a vpseval-*-peak-b vpseval-*-peak-c
```

合并表按同一晚、同一台机器、同一配置、同一节点列成功、失败和缺测次数，并给出成功回程的最低值、中位数和最高值。未选省份不进该节点的次数。同一测速开始秒的相同结果只计一次，冲突样本跳过该秒的复测统计。例：三次分别为 240 Mbps、失败、80 Mbps，应写“两次成功，中位 160 Mbps，一次连接失败”。同晚复测用于观察短时波动，跨晚重复触线仍按不同日期统计。

MeowVPS 的美西横评分别记录家宽和 IDC 出口，并在三个预定时刻复测。这里的 TQ IPv4 单线程测的是对象存储端点；家宽体验要由已知家宽接入的对端补测。引用较差的一轮作波动样例时，随文给出选样依据与其余轮次。[美西优化线路横评](https://meowvps.com/blog/benchboxus/) · [TQ 测速实现](https://github.com/ibsgss/TcpQuality/blob/main/runTcpQuality-core.sh)

**结论分三级,写法不同**(前两级 `--merge` 自动给出):
1. **这晚触线**:一次晚高峰某地某网回程 <50 Mbps 或重传 ≥5%。写“X 月 X 日晚高峰,广东移动回程 15 Mbps、重传 7.5%”,提醒对应地区读者。
2. **重复触线**：在同一分组、同一节点上，至少两个不同日期的晚高峰实测触线。列出命中日期、速度和重传。
3. **已定位拥塞点**:有逐跳证据(同一时刻 mtr/nexttrace 某跳起持续丢包或延迟陡升,且后续跳一致)。只有这一级才写“XX 互联点拥塞”。端到端降速加路径标签相同,只够第 1、2 级。

---

### 3.4 回程补充维度(优质测评标配)

- **IPv4 大包回程**:见第 4 节(防藏路由),社区测评单列一项。
- **三网测速(拉流)**:TQ `--only-speedtest`,北上广三网单线程回程/去程速度 + 延迟 + 重传(脚本第 2d 段)。线路等级只说明走哪条线,速度才说明实际能跑多少。
- **IPv6 回程**:很多机器 v6 走完全不同的线路,单独 traceroute v6 三网。
- **教育网(CERNET)回程**:`nexttrace` 到 CERNET 骨干(如 `202.112.x`),校园网用户关心。
- **单线程测速**:三网单线程下载速率(晚高峰最能暴露拥塞),与多线程分开看。

## 4. 藏路由识别:大小包一致性 ⭐⭐(本评测差异化)

**问题**:部分商家只做 ICMP / 小包优化——`ping`、默认 `traceroute`(小包)看到漂亮的 CN2 GIA,但真实 TCP 大流量走劣化线路。普通测评会被骗。

**三种藏法**(来自 NodeSeek TQ 作者):
1. **ICMP 优化**:1200B 大 ICMP 仍走优化线路,TCP 走劣化
2. **TCP 小包优化**:无负载 SYN 走优化,带较大 payload 走劣化
3. **握手优化**:握手阶段 40–60ms,连接建立后(无论大小包)劣化到 160–190ms

### 识别方法

**主力工具 TcpQuality(TQ)**——专为大小包 / 握手优化设计:

```bash
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://tcpquality.ibsgss.uk/run)
# -c 每节点发包数(默认30) -s IP包总长(0=无负载SYN) -p 并行节点(默认16)
```
TQ 对比无负载 SYN 与大 SYN 的回程。TQ 测速表的“回程延迟”列是测速端 TLS 握手耗时的一半(`tq-core.sh` 显示层),仍是建连阶段的值,不能证明建连后没有劣化。

**脚本第 3 段**(分运营商,各网独立判定、独立扣分):

- 锚点:默认用各运营商自己的上海 zstaticcdn 节点(`sh-{ct,cu,cm}-v4.ip.zstaticcdn.com`,端口 80,不通换 443)。`www.baidu.com` 在境外常解析到海外节点,不再用作锚点。北上广川某地追踪超时判“未识别”时重试一次,仍无结果不计入线路均值。自定义锚点写 `--cn-anchor cu:<host>`。
- 大小包:nping TCP SYN 无负载 / 600B / 1200B 三档,每档 30 包;大包比小包多丢 >10 个百分点(≥3 包)才算额外丢包;小包丢包 ≥5% 时丢包差不判定。1200B 被防火墙丢弃时退回 600B;两档都被丢,该网标 NA,不扣分。
- ICMP↔TCP 路径:同一锚点各跑一次 ICMP 与 TCP 追踪,精品线(电信 CN2、联通 9929、移动 CMIN2)只在 ICMP 出现 = ICMP 优化。
- 握手延迟差异(观察):脚本比较锚点 SYN RTT 与 TQ 上海行的 TLS 半程(差值 >40ms 且 >1.3 倍,重传 <2% 时才提示)。两者端点不同、都不是流内 RTT,只用来提示“值得复核”,不计分。
- 握手后劣化的判定用长流:同一对端点、同一方向,比较该连接的最低 RTT 和负载下的 RTT。

```bash
# 本机(VPS)
./vps-eval.sh --longflow 60 --probe-access home
# 家宽端(按提示的命令;-R = 回程,本机发往家宽)
iperf3 -c <VPS_IP> -p 5201 -R -t 60
```

脚本每秒用 `ss -ti` 采样数据连接:`minrtt`(该连接见过的最小 RTT,≈ 路径基础 RTT)作基线,平滑 `rtt` 的中位数和 P90 作流内 RTT,另记重传和吞吐。基线和流内值出自同一条连接,端点一致。控制连接受延迟确认影响,只作参考。机房挡 5201 时用 `--longflow 60:<已放行端口>`。记录传输方向、吞吐和重传，对照连接最低 RTT 与流内 RTT。定位具体链路还需同一时段的逐跳观测与对照。

**长流波动**。由操作者用 `--probe-access home|idc|unknown` 记录对端接入类型；同城家宽与 IDC 各留一份结果。单流运行会将 iperf3 服务端的每段起止秒数和吞吐写入 `intervals.tsv`，只含时间与 Mbps。摘要列出时长 0.90–1.10 秒的区间数、最低值、中位数和最高值。零速区间保留，短尾段可在 TSV 查看；多流结果只保留原始输出及 RTT 观察。方向按服务端收发表确定。文章引用波动时，把方向、对端省份及运营商、接入类型和采样时段放在同一行。

**手工交叉验证**:

```bash
nexttrace -T <目标IP>        # TCP SYN 模式
nexttrace <目标IP>           # 默认 ICMP,路径不同 = 可疑
```

大包测法用 TQ 或 nexttrace,不用 `mtr -s 1400`:mtr 的 TCP 模式会把包长重置成小包,测不出大包差异。

**流内延迟**：用同一条长连接的 RTT 样本描述负载下的变化。TQ 的 TLS 半程延迟仅供挑选复测节点。

### 判读
- 小包优质、大包劣化时，列出同端点各档 RTT 和丢包率。真实业务影响用长流或实际下载复核。
- **已知局限**(写进方法声明):TQ 大包检测是 Nping 在 SYN 里塞随机数据,属**实验性诊断**,不等于真实大包丢包率 / TCP 重传率;结论要配合实际拉流/下载佐证

---

## 5. BGP 拓扑详解(bgp.tools)⭐

用 [bgp.tools](https://bgp.tools/) 看 VPS 的 AS 级连接关系,判断**上游质量**和**国际互联**。

### 5.1 怎么读拓扑图
1. 查 VPS IP 的**起源 ASN**,看 **Upstreams** 一栏
2. bgp.tools 的判定规则(官方 [KB](https://bgp.tools/kb/what-is-a-upstream)):
   - AS 路径里出现 **Tier 1**,则路径上的 ASN 视为上游关系
   - 路径上相邻两个 ASN 显示为 **peer**
   - Tier 1 名单:NTT 2914、Lumen 3356、Telia 1299、GTT 3257、Cogent 174、Zayo 6461、Tata 6453、HE 6939(仅 IPv6)等
3. **关键**:bgp.tools 是对公开路由表的**观测推测,不代表合同关系**,也不代表回程真的走这条——最终以第 3 步双向实测为准

### 5.2 线路机:从拓扑找回国骨干
看上游/路径里是否直连国内骨干:CN2(AS4809)、163(AS4134)、联通(AS4837/9929)、CMI(AS58453)。有直连 ≠ 回程走它,仍需实测确认。

### 5.2b 脚本自动部分(第 6b 段)

- 起源 ASN、前缀、上游:RIPEstat `network-info` + `asn-neighbours`(left 侧邻居按可见度取前 6,近似上游)。最终以 bgp.tools 人工复核为准。
- /24 同段黑名单:同段 254 个地址查 Spamhaus ZEN、Barracuda、SpamCop。先用测试记录 127.0.0.2 验证每个列表可用,公共 DNS 被 Spamhaus 拒绝时该列表跳过并提示。AbuseIPDB 需要 API key,仍手工查。

### 5.3 落地机:国际互联质量
- 上游是否接优质 Tier 1 / 大 IXP(HE、Cogent、Telia、NTT)
- peer 丰富度(peer 多 = 到各目标站路径短、少绕路)
- 辅助脚本 `nitefood/asn`:把邻居分上游/下游/不确定,标出经过的 IXP
- 命令行看每跳 ASN:`traceroute -A <IP>` 或 `mtr -z <IP>`

### 5.4 落地机到各地延迟
对真实 CDN 与网站做 HTTPS 连接(脚本第 4 段):curl `-w` 取 `time_namelookup/connect/appconnect/starttransfer`,得 TCP 握手、TLS、首字节,每目标 3 次取中位。目标:Cloudflare/Akamai/Fastly/CloudFront、Google/YouTube/Netflix、ChatGPT/Claude、GitHub、Telegram API、Microsoft。计分只用 TCP 握手(首字节受对端处理影响;curl 带 `-4`,避免双栈不完整时先试 IPv6 造成约 200ms 虚高),且只对就近边缘的 CDN / 任播目标计分;GitHub、Telegram API 是单源站,握手延迟反映机房到源站的物理距离,只报不计分,避免亚太机房被欧美源站拉低。403 多为对端反爬,连接已建立。

> 参考:NetQuality(nq 网络段)的国际互连用 iperf 打五大洲公共测速点([xykt/NetQuality](https://github.com/xykt/NetQuality));TcpQuality `--intl` 测 Telegram DC1–5([ibsgss/TcpQuality](https://github.com/ibsgss/TcpQuality))。真实网站连接更贴近代理落地体验,两者可并看。

---

## 6. IP 纯净度与解锁(落地机核心)⭐

**已知痛点:单个脚本会误判**(平台改版后判错、DNS 解锁被当原生、原生 IP vs 广播 IP 不分)。因此**多脚本交叉 + 手动复核**。

### 6.1 解锁脚本(至少跑两个对比)

```bash
# lmc999 RegionRestrictionCheck:30+ 服务含 AI,社区维护最勤
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://raw.githubusercontent.com/lmc999/RegionRestrictionCheck/main/check.sh) -R 0
```

```bash
# xykt:覆盖最全
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://Check.Place/UnlockTest.sh)
```

```bash
# Netflix 专用,区分"仅自制剧"与"完整解锁"(真解锁要非自制剧)
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://raw.githubusercontent.com/sjlleo/netflix-verify/master/fv.sh)
```

### 6.2 必测平台清单

**流媒体**:Netflix(**原生 vs 仅自制剧** + DNS/原生解锁)、Disney+、YouTube Premium、Prime Video、HBO Max/Max、Hulu、TikTok、Spotify
**AI**:ChatGPT、Claude、Gemini、Grok、Perplexity、Sora、Meta AI、Copilot、DeepSeek/Kimi(国内向)

> `adsorgcn/vpscheck` 对 AI 平台覆盖较全(ChatGPT/Gemini/Claude/Grok/DeepSeek/Kimi)并带 AbuseIPDB + Scamalytics 风险分,可作 AI 解锁补充。

### 6.2b 脚本自动部分(第 5 段)

- lmc999 主判(`-R 0` 只测跨国平台,避免卡在交互菜单;本土平台按 6.1 手工补),结果按源码字符串分四档:完整解锁(1 分)/ 部分解锁(0.5 分:Netflix 仅自制剧、ChatGPT 仅 App 或仅网页)/ 未解锁 / 失败或未知(不计入分母)。
- 第二来源:脚本自带 curl 复核 Netflix(两部非自制剧标题页)、Claude(地区拦截跳转)、ChatGPT(`cdn-cgi/trace` 的 loc)。两者分歧取低档并标 ⚠。
- DNS 解锁识别:系统解析与 1.1.1.1 DoH 结果无交集,且两边 IP 的起源 ASN 不同 → 标“疑似 DNS 解锁”(只比 IP 会被 CDN 地理解析误报),附 `/etc/resolv.conf` 的 nameserver。
- xykt、netflix-verify 仍按 6.1 手工跑,输出格式未接入脚本。

### 6.3 手动复核(脚本报的可疑项逐条验)

```bash
# Netflix:200 可访问 / 403 封锁
curl -sI "https://www.netflix.com/title/81280792" -o /dev/null -w "%{http_code}\n"
# ChatGPT:看落地地区 / 是否 warp
curl -s https://chat.openai.com/cdn-cgi/trace | grep -E 'loc=|warp='
```

### 6.4 IP 纯净度
- IP 类型:原生 / 广播、住宅 / IDC
- 风控分:AbuseIPDB、Scamalytics、IPQualityScore
- 黑名单:Spamhaus 等;25 端口是否放开(邮件向)
- DNS 是否与出口地区一致(防 DNS 解锁被误判成原生)

```bash
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://IP.Check.Place)   # xykt IP 质量
```

---

> **内行观点(两条,别踩)**:① **落地适合与否 ≠ IP 风控分**——落地看解锁广度和国际互联,一个高风控分的 IP 照样能做好落地(参考 NodeSeek [post-578682](https://www.nodeseek.com/post-578682-1))。② **"原生 IP" 是被滥用的伪概念**——真正该看的是解锁结果和 IP 归属是否与出口地区一致,不是商家宣传的"原生"标签。

## 7. 稳定性(分时段 + 多日)

- 晚高峰复测速度 / 路由(对比白天,看衰减)
- 多日在线率:挂监控(本仓库 **mjj 探针** / UptimeRobot)
- 跑轻服务数日,看是否无故重启、被限速、流量虚标
- 文章涉及 4K 播放时，用同一家宽、设备和片源在晚高峰复测。记录地区、运营商、时间、起播秒数、连续播放时长和卡顿次数，再跳到未缓冲位置，记录恢复播放的秒数或等待超时。[HostLoc 同晚播放与拖动体验](https://www.hostloc.net/thread-161440-1-1.html)

### 7.1 备份恢复（套餐提供备份且有专用测试实例时）

1. 在空的测试实例上启动轻量服务，通过专用测试路径返回唯一标记 A。先从外部直连源站，确认响应为 A，再创建备份并记下备份点。备份完成后，把标记改成 B，确认外部已读到 B。
2. 对该测试实例恢复刚才的备份，或恢复至独立测试实例。记录提交时间、面板任务完成时间和目标实例地址。从外部绕过缓存，按固定间隔请求恢复目标的测试路径，记录首次重新读到 A 的时间和探测间隔。读到 B、错误页或超时，分别记录实际结果。
3. 用“提交到首次读到 A”计算本次恢复用时。到观察截止仍无法验证时，写截止时间和最后一次响应。面板不可访问也单独记录；涉及工单时分别记首次回复、问题解决时间。结果随评测披露，不计入代理线路分。

恢复目标须是可覆盖的专用测试实例。只有在用实例且无法另建恢复目标时，按已有证据填写“商家标称支持，恢复未实测”。[NodeSeek 面板与恢复实测](https://www.nodeseek.com/post-257204-1)

---

## 7.5 常见坑与校准(实战)

社区踩坑合集,逐条对应到本流程的动作:

| 坑 | 表现 | 怎么防 |
|---|---|---|
| **测试 IP 与交付 IP** | LG 与样机可能分配到不同网段 | 用第 1 节的同源测试核对实际路径。网段差异本身不足以判定线路不同。 |
| **测速文件太小/单独限速** | 100MB 几秒跑完、商家给测速文件单独开大带宽 | 下公开不限速大文件(系统镜像)对比;看持续速率不看峰值 |
| **实测速率低于标称端口** | 晚高峰某方向吞吐偏低 | 写明时段、两端、方向、并发数和 Mbps。固定配置换对端、跨时段复测，查本机负载与限速条款。端口占比只描述这条路径的吞吐；认定超售需有宿主或上游容量与分配记录等独立证据。 |
| **测速节点同机房作弊** | 商家自带 speedtest/iperf 节点在自己网内,虚高 | 国际测速用机房外公网节点,别只信商家自带节点 |
| **GIA 实为 GT** | 见 59.43 就当 GIA | 见上表:查 202.97 中转 |
| **ICMP/小包优化** | ping 漂亮、真实 TCP 大流量劣化 | 第 4 步 TCP 大小包(非 ICMP) |
| **CPU 性能波动** | 同一负载耗时增加 | 记录本机负载、可取得的 steal% 和同配置多时段跑分。steal 升高提示 vCPU 等待调度，宿主资源分配情况另行核实。 |
| **软文** | 联盟测评测速永远跑满、跑路机也吹 | 官网/LG/软文只作参考,结论落在自测 |
| **nq/质检 nodata** | ASN、回程、风控分空白 | **数据源 API 限流/封禁**(如 ip.sb 403),非机器问题:隔几分钟重测、换源或配 token |

## 8. 结论与性价比

| 维度 | 说明 |
|---|---|
| 一句话定性 | 买 / 观望 / 不推荐 + 理由 |
| 适用角色 | 线路机 / 落地机 / 家宽落地,各给适配度 |
| **藏路由提示** | 若发现小包优化、大包劣化,**必须点名** |
| 单价拆解 + 横向对比 | 选同价位、同用途产品对照，列明入选条件、每项证据来源及观察期。缺少长期样本时将长期表现标为“未评级”，仅有标称值的项目不参加实测排名。 |
| 风险 | 超售、跑路史、线路高峰降级、IP 风控 |

复测旧产品时，先核对新旧样机的 SKU、机房、端口和流量计费，再核对路由或上游发生了哪些变化。相同商家的其他型号仅作背景。结论写清对哪个运营商、哪个方向、哪种用法有影响，并保留前一次测试日期和原结论。MeowVPS 的 FlawlessNode 复测标明实际测试的 PRO XS，区分同系列套餐，并单列上游变化与移动去程的使用影响。[FlawlessNode PRO 复测](https://meowvps.com/blog/flawlessnode9929re/) · [样机来源与修订说明](https://meowvps.com/about/)

### 8.1 插图

发到 wiki 的插图按 `docs/figure-spec.md` 做：用 `kb-tools/figs/kbfig.py` 写出图脚本，数据从测评 Markdown 读，SVG 明暗两套配色；截图要配 `.dark` 版本。`node kb-tools/build.js --check` 的 `site/figure` 规则会拦下白底图。

---

## 附 A:拿到机器后的执行顺序(可复用清单)

```text
1. 记样机来源和实际 SKU / 查商家、TOS、标价与续费 / 查库存
2. vps-eval.sh --tag pre(回程、藏路由、TQ 测速、国际互联、解锁、BGP 与 /24 同段;要 nq 基线和分享链接加 --share)
3. 紧接着调优,vps-eval.sh --tag tuned --profile speed --speed-provinces sh
3b. 握手差异有提示时,家宽端跑 --longflow 长流复核
4. 国内三网宽带跑去程 nexttrace -T → raw/route-fwd-*.txt
5. bgp.tools 复核上游;AbuseIPDB 查本机与同段
6. 解锁:脚本结果 + xykt + netflix-verify 交叉 → 可疑项手动 curl 复核
7. 北京时间 20:00–23:00 跑 vps-eval.sh --tag peak --profile speed(同一配置;写“重复触线”要隔天再跑一次)
8. vps-eval.sh --merge 全部目录 → 对比表 + 晚高峰结论
9. 核对 report.md 摘要中的缺测和需复核项。播放和备份恢复结论附第 7 节的记录。未执行的项目标“未实测”，已执行但失败的项目写实际结果。
```

**第三方上传**:默认只在本机采集。TQ 带 `--no-rank-upload`;NodeQuality 不跑。加 `--share` 后 TQ 生成分享链接、NodeQuality 运行并上传,两者都会把完整公网 IP 发给对方服务。

**可复现**:`score.json` 分两层。`facts` 是原始事实:各地回程判线结果、各网藏路由分、每个测速节点的状态(ok / failed / missing)与数值、国际互联各目标握手、解锁各平台结论。分数全部由 `facts` 经同一个评分函数算出,正式运行和 `--rescore` 走同一条路径。另记 `version.measure`(采集方法)、`version.scoring`(评分规则)、脚本与外部脚本(lmc999、TQ 入口、IP 质量、backtrace)的 sha256 前 16 位、匿名 `machine_id`(machine-id 与 IP 的哈希前 12 位)、角色、测速省份、是否分享等选项、测速时的内核网络配置、测速前 5 秒本机流量、北京时间与窗口、各段流量。

**重算**:评分规则改了,跑 `./vps-eval.sh --rescore <目录>...`,在原目录写 `score.s5.json` 并打印“原评 → 重算”。文章写“原评 53,按 s5 红线封顶 40”。m3 及更早的记录没有 `facts`,脚本按旧字段重建并提示:旧记录把 failed 节点存成 null,只能当缺数,重算会偏高。

**s4 改动**(相对 s3):exit/both 的测速分改用 relay 同一对数刻度,failed 节点记 0(s3 跳过 failed,缺测反而抬分);线路全部未识别时记 NA 并剔除归一(s3 按 30 分计)。

**s5 改动**：线路机三网平均要求北上广九个不同节点都有测速结果。成功的回程需同时有重传和去程结果，明确失败的方向按零分计。缺行、重复行或只选一个省时保留单网观测分。合并优先读取与当前原始记录匹配的 `score.s5.json`。原始命令行、自定义锚点及输出路径不写入新版评分文件。

**测速前本机流量**:TQ 开跑前采 5 秒网卡速率。超过 5 Mbps 说明本机代理等服务在跑,速度偏低,摘要列入“需复核”。先停掉服务再测。

**测速覆盖**:每网预期节点数 = `--speed-provinces` 的省份数(默认北京、上海、广东 3 个)。`failed` 记连接失败(按 0 Mbps,触发红线);整行缺失或字段为 `-` 记缺数,不计。某网 0/3 时只发线路等级,三网平均按上述 s5 覆盖规则生成。晚高峰按节点报告触线；只有当次北上广九个节点均有回程和重传、且全部在阈值内，才报告九节点全部达标。

NodeQuality 启动后会依次问 4 个 y/n 问题,脚本自动作答:硬件 y、IP 质量 n(第 6 段已单独跑)、NetQuality 低流量模式 l(`--nq-full` 改为完整测速)、回程路由 y。TQ 测速带 `-v4 --province bj --province sh --province gd`:只测 IPv4 北上广三网;指定省份后 TQ 跳过 Apple CDN 满速测试(1 Gbps 端口单次约 2.5 GB,10 Gbps 端口可达 6 GB,脚本不用这项)。报告末尾的「流量」表按段列出本机网卡收发字节,已按开始前空闲 5 秒的速率扣除底噪;合计也写进 `score.json` 的 `traffic`,`--merge` 显示每次花费。

脚本默认在测完后卸载本次安装的包(nmap、jq 等)和 nexttrace 二进制,依赖库保留;`--keep-tools` 保留全部。xykt IP 质量脚本带 `-y` 会自行装依赖,这部分不在卸载范围内。

## 附 B:一键命令速查

```bash
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://run.NodeQuality.com)              # nq 基线(沙箱无痕)
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://tcpquality.ibsgss.uk/run)       # TQ 大小包/握手优化
curl --proto '=https' --proto-redir '=https' -fsSL https://nxtrace.org/nt | bash                                # NextTrace 安装
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://raw.githubusercontent.com/lmc999/RegionRestrictionCheck/main/check.sh) -R 0                     # lmc999 解锁
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://Check.Place/UnlockTest.sh)        # xykt 解锁
bash <(curl --proto '=https' --proto-redir '=https' -fsSL https://IP.Check.Place)                           # xykt IP 质量
```

---

### 参考来源
- [MeowVPS(ICMP不可达喵)](https://meowvps.com/) · [关于/方法](https://meowvps.com/about/) · [路由规划解答](https://meowvps.com/blog/answer/) — 分用途测、查底细、发布后修订
- [NodeQuality (LloydAsp)](https://github.com/LloydAsp/NodeQuality) · [介绍(老唐笔记)](https://oldtang.com/14151.html) — 沙箱无痕 + 聚合 + 分享链接
- [TcpQuality (ibsgss)](https://github.com/ibsgss/TcpQuality) · [握手优化检测(NodeSeek)](https://www.nodeseek.com/post-842786-1) · [大小包检测局限(NodeSeek)](https://www.nodeseek.com/post-833373-1) — 藏路由/假优化识别与其局限
- [bgp.tools 上下游判定 KB](https://bgp.tools/kb/what-is-a-upstream) · [nitefood/asn](https://github.com/nitefood/asn) — 拓扑判读
- [lmc999 RegionRestrictionCheck](https://github.com/lmc999/RegionRestrictionCheck) · [xykt Check.Place](https://check.place/) · [sjlleo netflix-verify](https://github.com/sjlleo/netflix-verify) · [adsorgcn/vpscheck](https://github.com/adsorgcn/vpscheck) — 解锁交叉验证
- [vpsknow 2026 工具集](https://vpsknow.com/vps-tools) — 四维评测口径与晚高峰复测
- [CN2 GIA/GT 路由特征(59.43 vs 202.97)](https://github.com/qerzcyl/cn2-gia-routing) · [云数方舟 GIA 回程判定](https://www.yunark.cn/17600.html) — GIA/GT 区分
- [全国各省三网 TCP-Ping 锚点(zstaticcdn)](https://www.nodeseek.com/post-68572-1) — `{省}-{ct|cu|cm}-v4.ip.zstaticcdn.com`,**仅 TCP-Ping**;mjj 已内置
- [oneclickvirt/backtrace](https://github.com/oneclickvirt/backtrace) — 维护中的回程判线路工具,已区分 CN2GIA/CN2GT/9929/4837/CMIN2/CMI/CTGNET,可作交叉校验
- [VPS 测评避坑(vpsknow)](https://vpsknow.com/guides/vps-provider-claims-without-benchmarks-guide) — 测试IP≠到手IP、测速文件陷阱、软文识别
