#!/usr/bin/env bash
# =============================================================================
# vps-eval.sh —— VPS 代理适用度一键评测(面向中国 MJJ / 代理用途)
#
# 在被测 VPS 上以 root 运行,自动完成:
#   回程三网线路分级 / 藏路由(分运营商 TCP 大小包 · ICMP↔TCP 路径 · 握手后延迟)
#   国际互联 / 解锁(lmc999 + 自带 curl 复核 + DNS 解锁识别)/ IP 质量 / BGP 上游与 /24 同段黑名单
# 并给出透明可复算的 0–100 分:线路机(relay)按电信/联通/移动分别打分;落地机/均衡给综合分。
#
# 用法:
#   bash <(curl -fsSL <你的地址>/vps-eval.sh) [选项]
#   或  ./vps-eval.sh --role relay --tag peak
# 选项:
#   --role relay|exit|both   评分口径(线路机/落地机/均衡),默认 both
#   --sample-source purchased|vendor|loan|unknown  样机来源(自购/商家送测/借测/未记录)
#   --probe-access home|idc|unknown  长流对端接入类型，由操作者提供，仅用于 --longflow
#   --tag <名>               时段标签(如 pre / tuned / peak),写进目录名与 score.json,供 --merge 合并
#   --cn-anchor [ct:|cu:|cm:]<host>  大小包锚点;可重复。默认三网各用上海 zstaticcdn 锚点。
#                            不带前缀的 host 只算电信。
#   --provinces sh|core|all  回程地区代表点:sh=上海;core=北上广川(默认);all=再加鄂/辽/豫
#                            另测教育网 CERNET 回程 + IPv6 三网回程(有 v6 时)
#   --skip-unlock / --skip-speed / --skip-nq / --skip-backtrace / --skip-neighbors / --skip-ipq
#   --speed-provinces <列表>  TQ 测速省份,逗号分隔,取自 bj,sh,gd(默认全部 3 个)。只给 sh 时流量约 1/3
#   --profile full|speed     full(默认)跑全部段;speed 只跑回程线路、藏路由、测速,用于晚高峰复测
#                            (跳过教育网、IPv6、backtrace、国际互联、解锁、IP 质量、NodeQuality、BGP)
#   --nq-full                NodeQuality 的 NetQuality 跑完整测速(默认低流量模式)
#   --share                  允许第三方上传:TQ 生成分享链接、运行 NodeQuality(两者都会把完整公网 IP 发给对方服务)
#                            默认只在本机采集,不跑 NodeQuality,TQ 带 --no-rank-upload
#   --longflow <秒>[:端口]   只做长流测量(默认端口 5201;机房挡端口时换已放行的端口):本机开 iperf3 服务端,等家宽端连入,采样流内 TCP RTT(见 workflow 4 节)
#   --keep-tools             保留本次安装的工具(默认测完卸载本次装的包与二进制)
#   --out <dir>              输出目录(默认 ./vpseval-<时间>[-<tag>])
#   --merge <dir>...         只合并多次运行的 score.json,输出对比表与晚高峰结论(本机需 jq,不测量)
#   --rescore <dir>...       用当前评分规则重算 score.json 里的原始事实,写 score.<评分版本>.json(本机需 jq)
#   --selftest               只跑内置夹具自检(解析器与评分函数),不测量
#
# 评分完全来自本脚本直接测得的确定性指标;nq / 解锁 / IP 脚本的原始输出另存 raw/ 供人读。
# report.md 与 score.json 里的 IP 只到 C 段;raw/ 保留完整原始输出,公开前自行打码。
# =============================================================================
set -uo pipefail
# 测量版本:采集方法变了就改;评分版本:权重、红线、计分规则变了就改。score.json 两个都记,旧成绩可按新规则重算。
MEASURE_VERSION="m5-2026.11.28"
SCORING_VERSION="s5-2026.11.28"
# 完整下载成功后才执行,包括备用源和重定向。
fetch_tool(){
  curl --proto '=https' --proto-redir '=https' -fsSL --max-time 60 -o "$2" "$1" || { rm -f "$2"; return 1; }
}

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "需要 bash ≥ 4(当前 ${BASH_VERSION:-未知})"; exit 1
fi

# ---------- 参数 ----------
ROLE="both"; PROV="core"; TAG=""; MODE="run"
SPEED_PROVS="bj,sh,gd"; PROFILE=full; SKIP_IPQ=0
SAMPLE_SOURCE=unknown; PROBE_ACCESS=""
SKIP_UNLOCK=0; SKIP_NQ=0; NQ_FULL=0; SHARE=0; LONGFLOW=0; SKIP_BT=0; SKIP_SPEED=0; SKIP_NB=0; KEEP_TOOLS=0; OUT=""
declare -A ANCHOR=()
MERGE_DIRS=()
while [ $# -gt 0 ]; do
  case "$1" in --role|--sample-source|--probe-access|--tag|--cn-anchor|--provinces|--out|--longflow|--speed-provinces|--profile) [ $# -ge 2 ] || { echo "$1 需要参数"; exit 1; };; esac
  case "$1" in
    --role) ROLE="$2"; shift 2;;
    --sample-source) SAMPLE_SOURCE="$2"; shift 2;;
    --probe-access) PROBE_ACCESS="$2"; shift 2;;
    --tag) TAG="$2"; shift 2;;
    --cn-anchor) case "$2" in ct:*|cu:*|cm:*) ANCHOR[${2%%:*}]="${2#*:}";; *) ANCHOR[ct]="$2";; esac; shift 2;;
    --provinces) PROV="$2"; shift 2;;
    --skip-unlock) SKIP_UNLOCK=1; shift;;
    --skip-nq) SKIP_NQ=1; shift;;
    --skip-backtrace) SKIP_BT=1; shift;;
    --skip-speed) SKIP_SPEED=1; shift;;
    --skip-neighbors) SKIP_NB=1; shift;;
    --skip-ipq) SKIP_IPQ=1; shift;;
    --speed-provinces) SPEED_PROVS="$2"; shift 2;;
    --profile) PROFILE="$2"; shift 2;;
    --keep-tools) KEEP_TOOLS=1; shift;;
    --nq-full) NQ_FULL=1; shift;;
    --share) SHARE=1; shift;;
    --longflow) LONGFLOW="$2"; MODE=longflow; shift 2;;
    --out) OUT="$2"; shift 2;;
    --merge) MODE=merge; shift; while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do MERGE_DIRS+=("$1"); shift; done;;
    --rescore) MODE=rescore; shift; while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do MERGE_DIRS+=("$1"); shift; done;;
    --selftest) MODE=selftest; shift;;
    *) echo "未知参数:$1"; exit 1;;
  esac
done
case "$SAMPLE_SOURCE" in
  purchased) SOURCE_LABEL=自购;; vendor) SOURCE_LABEL=商家送测;; loan) SOURCE_LABEL=借测;; unknown) SOURCE_LABEL=未记录;;
  *) echo "--sample-source 只接受 purchased|vendor|loan|unknown" >&2; exit 1;;
esac
if [ "$SAMPLE_SOURCE" != unknown ] && [ "$MODE" != run ]; then
  echo "--sample-source 用于采集时记录样机来源" >&2; exit 1
fi
if [ -n "$PROBE_ACCESS" ] && [ "$MODE" != longflow ]; then
  echo "--probe-access 用于标记 --longflow 的对端" >&2; exit 1
fi
case "${PROBE_ACCESS:-unknown}" in
  home) ACCESS_LABEL=家宽;; idc) ACCESS_LABEL=IDC;; unknown) ACCESS_LABEL=未记录;;
  *) echo "--probe-access 只接受 home|idc|unknown" >&2; exit 1;;
esac
case "$ROLE" in relay|exit|both) ;; *) echo "--role 只接受 relay|exit|both"; exit 1;; esac
case "$PROV" in sh|core|all) ;; *) echo "--provinces 只接受 sh|core|all"; exit 1;; esac
case "$PROFILE" in full) ;; speed) SKIP_UNLOCK=1; SKIP_NQ=1; SKIP_BT=1; SKIP_NB=1; SKIP_IPQ=1;; *) echo "--profile 只接受 full|speed"; exit 1;; esac
SPEED_PROVS=$(tr ', ' '\n\n' <<<"$SPEED_PROVS" | grep . | sort -u | paste -sd, -)
for x in ${SPEED_PROVS//,/ }; do case "$x" in bj|sh|gd) ;; *) echo "--speed-provinces 只接受 bj,sh,gd 的子集"; exit 1;; esac; done
[ -n "$SPEED_PROVS" ] || { echo "--speed-provinces 不能为空"; exit 1; }
SPEED_EXPECTED=$(tr ',' '\n' <<<"$SPEED_PROVS" | grep -c .)

C_B=$'\e[1m'; C_G=$'\e[32m'; C_Y=$'\e[33m'; C_R=$'\e[31m'; C_N=$'\e[0m'
log(){ printf '%s\n' "$*"; }
# 分段流量:读默认网卡计数器,每进入新段记录上一段的收发字节(含本机其他进程的流量)
NIC=""; TR_LAST_RX=0; TR_LAST_TX=0; TR_LAST_T=0; TR_SEC=""; TR_START_RX=0; TR_START_TX=0
nic_bytes(){ [ -n "$NIC" ] && echo "$(cat /sys/class/net/$NIC/statistics/rx_bytes 2>/dev/null || echo 0) $(cat /sys/class/net/$NIC/statistics/tx_bytes 2>/dev/null || echo 0)" || echo "0 0"; }
traffic_mark(){ # $1 新段名(空=结束)
  [ -z "$NIC" ] && return
  local rx tx; read -r rx tx <<<"$(nic_bytes)"
  if [ -n "$TR_SEC" ]; then
    printf '%s\t%s\t%s\t%s\n' "$TR_SEC" "$((rx-TR_LAST_RX))" "$((tx-TR_LAST_TX))" "$(( $(date +%s)-TR_LAST_T ))" >> "$RAW/traffic.tsv"
  fi
  TR_SEC="$1"; TR_LAST_RX=$rx; TR_LAST_TX=$tx; TR_LAST_T=$(date +%s); }
hdr(){ traffic_mark "$*"; printf '\n%s==== %s ====%s\n' "$C_B" "$*" "$C_N"; }
strip_ansi(){ sed -r 's/\x1B\[[0-9;]*[mGKHF]//g'; }
mask_ip(){ case "$1" in *:*) printf "IPv6(已隐藏)";; *.*.*.*) printf '%s.x' "${1%.*}";; *) printf '%s' "$1";; esac; }

# =============================================================================
#  纯函数(无副作用,--selftest 覆盖)
# =============================================================================

# ---------- 分级(速度/延迟统一标准;报告只标差值,终端用颜色) ----------
#   速度 Mbps:≥200 绿 / 50–199 黄 / <50 红
#   国内三网延迟 ms:≤150 绿 / 151–240 黄 / >240 红
#   国际目标延迟 ms:≤50 绿 / 51–150 黄 / >150 红
#   丢包/重传 %:<0.1 绿 / <2 黄 / ≥2 红
lvl_speed(){ awk -v v="$1" 'BEGIN{ if(v !~ /^[0-9.]+$/)print "r"; else if(v>=200)print "g"; else if(v>=50)print "y"; else print "r" }'; }
lvl_lat_cn(){ awk -v v="$1" 'BEGIN{ if(v=="NA"||v=="")print "r"; else if(v<=150)print "g"; else if(v<=240)print "y"; else print "r" }'; }
lvl_lat_intl(){ awk -v v="$1" 'BEGIN{ if(v=="NA"||v=="")print "r"; else if(v<=50)print "g"; else if(v<=150)print "y"; else print "r" }'; }
lvl_loss(){ awk -v v="$1" 'BEGIN{ if(v=="NA"||v=="")print "r"; else if(v<0.1)print "g"; else if(v<2)print "y"; else print "r" }'; }
# 报告用:差 → **值** ↓;偏弱且 $3=b(回程/重传列)→ **值**;其余原样
mark(){ local l="$1" v="$2" f="${3:-}"
  case "$l" in r) printf '**%s** ↓' "$v";; y) if [ "$f" = b ]; then printf '**%s**' "$v"; else printf '%s' "$v"; fi;; *) printf '%s' "$v";; esac; }
tcol(){ case "$1" in g) printf '%s' "$C_G";; y) printf '%s' "$C_Y";; *) printf '%s' "$C_R";; esac; }

# 线路机分运营商评分用(晚高峰数据):
#   回程/去程速度 → 分:<50 Mbps 线性(50=40);≥50 取对数,100=60,200=80,≥400=100
#   回程重传 % → 分:<0.1=100 / <1=80 / <2=60 / <5=30 / ≥5=0
sp_pts(){ awk -v v="$1" 'BEGIN{ if(v !~ /^[0-9.]+$/ || v+0<=0){print 0;exit} if(v<50)s=40*v/50; else s=40+20*log(v/50)/log(2); if(s>100)s=100; printf "%.1f",s }'; }
rt_pts(){ awk -v x="$1" 'BEGIN{ if(x !~ /^[0-9.]+$/){print 0;exit} if(x<0.1)print 100; else if(x<1)print 80; else if(x<2)print 60; else if(x<5)print 30; else print 0 }'; }
# 可用性红线(看该运营商最差节点):回程 <50 Mbps 或重传 ≥5% → 封顶 40;回程 <100 或重传 ≥2% → 封顶 60
cap_of(){ awk -v s="$1" -v r="$2" 'BEGIN{ if(s==""||r==""){print 100;exit} if(s<50||r>=5)print 40; else if(s<100||r>=2)print 60; else print 100 }'; }
# 测速聚合:stdin 每行 "节点 重传% 回程Mbps 去程Mbps"(单位已去掉)。$1 = 每网预期节点数(默认 3:北京/上海/广东)。
# failed = 连接失败,按 0 Mbps 计并触发红线;其他非数字或整行缺失 = 缺数,不计。
# 输出每网一行:c 成功 失败 缺数 回程分 去程分 重传分 最差回程 最差重传(无数据写 NA)
speed_agg(){ awk -v E="${1:-3}" '
  function pts(v){ if(v<50)x=40*v/50; else x=40+20*log(v/50)/log(2); if(x>100)x=100; return x }
  function rpts(x){ return x<0.1?100:(x<1?80:(x<2?60:(x<5?30:0))) }
  function val(v){ if(v ~ /^[0-9]+(\.[0-9]+)?$/) return v+0; if(tolower(v)=="failed") return 0; return "" }
  { c=""; if($1 ~ /电信/)c="ct"; else if($1 ~ /联通/)c="cu"; else if($1 ~ /移动/)c="cm"; if(c=="")next
    u=val($3); d=val($4); r=($2 ~ /^[0-9]+(\.[0-9]+)?$/) ? $2+0 : ""   # 重传 failed/- = 缺数,不当 0%
    if(u=="") next
    if(tolower($3)=="failed") fail[c]++; else ok[c]++
    us[c]+=pts(u); un[c]++; if(!(c in mn) || u<mn[c]) mn[c]=u
    if(d!=""){ ds[c]+=pts(d); dn[c]++ }
    if(r!=""){ rs[c]+=rpts(r); rn[c]++; if(!(c in mx) || r>mx[c]) mx[c]=r } }
  END{ split("ct cu cm",C," ")
    for(i=1;i<=3;i++){ c=C[i]; o=ok[c]+0; f=fail[c]+0; m=E-o-f; if(m<0)m=0
      printf "%s %d %d %d %s %s %s %s %s\n", c, o, f, m,
        (un[c]?sprintf("%.0f",us[c]/un[c]):"NA"), (dn[c]?sprintf("%.0f",ds[c]/dn[c]):"NA"),
        (rn[c]?sprintf("%.0f",rs[c]/rn[c]):"NA"), ((c in mn)?mn[c]:"NA"), ((c in mx)?mx[c]:"NA") } }'; }
# 线路机单网分:$1 回程分 $2 线路 $3 重传分 $4 去程分 $5 藏路由扣分 $6 封顶
# 回程分为 NA(该网无任何测速记录)→ 输出 NA,只发线路等级,不用线路等级顶替得分;线路/重传/去程 NA → 剔除后归一
relay_score(){
  awk -v u="$1" -v l="$2" -v r="$3" -v d="$4" -v p="$5" -v c="$6" 'BEGIN{
    if(u=="NA"){ print "NA"; exit }
    v=.5*u; w=.5
    if(l!="NA"){ v+=.3*l; w+=.3 }
    if(r!="NA"){ v+=.1*r; w+=.1 }
    if(d!="NA"){ v+=.1*d; w+=.1 }
    v=v/w-p; if(v>c)v=c; if(v<0)v=0; printf "%.0f",v }'; }

# 整数均值(与 s3 一致:整除);无数据 → NA。stdin 每行一个数
int_mean(){ awk '$1 ~ /^-?[0-9]+(\.[0-9]+)?$/{s+=$1;n++} END{ if(!n)print "NA"; else print int(s/n) }'; }
# 北京时间与时段:epoch + 8h 用 UTC 格式化,不依赖 tzdata(精简系统里 TZ=Asia/Shanghai 会静默回落 UTC)
cn_time(){ date -u -d "@$(( $1 + 28800 ))" '+%F %H:%M' 2>/dev/null || echo "?"; }
cn_window(){ local h; h=$(( ( ($1 + 28800) % 86400 ) / 3600 )); [ "$h" -ge 20 ] && [ "$h" -lt 23 ] && echo peak || echo offpeak; }
# 全网单线程回程分(exit/both 的回程线路维度用):与 relay 同一对数刻度,failed 记 0,缺数不计
speed_all_pts(){ awk '
  function pts(v){ if(v<=0)return 0; if(v<50)x=40*v/50; else x=40+20*log(v/50)/log(2); if(x>100)x=100; return x }
  { u=$3; if(u ~ /^[0-9]+(\.[0-9]+)?$/) v=u+0; else if(tolower(u)=="failed") v=0; else next; s+=pts(v); n++ }
  END{ if(!n)print "NA"; else printf "%.0f\n", s/n }'; }
# 两项按 70/30 合成,一项 NA 时用另一项,都 NA → NA
blend73(){ awk -v a="$1" -v b="$2" 'BEGIN{ if(a=="NA"&&b=="NA")print "NA"; else if(b=="NA")print a; else if(a=="NA")print b; else printf "%.0f\n", a*0.7+b*0.3 }'; }

# ---------- 电信跨境段:CN2 GIA / GT / 163 ----------
# 判据(references/workflow.md 3.1 节,NodeSeek post-754155):
#   · 202.97 出现在 59.43 之前 → GT;全程无 202.97 → GIA;全程无 59.43 → 163
#   · 首个 202.97 的前一个应答跳是 59.43.244/245/246(CN2 出口/CN2→163 衔接)→ GT
#   · 首个 202.97 之前有 I-C 段 59.43(nexttrace 分段标记),或 ≥2 跳 59.43 → GIA(省内末段 202.97 仍是 GIA)
#   · 只有 1 跳 59.43 就接 202.97 → GT(待核)
#   nexttrace 对 59.43 的地理标注常写“中国”,即使在境外,所以不用地理字段判断境内外。
ct_cross(){ awk '
  $1 ~ /^[0-9]+$/ { n++; ip[n]=$2; ln[n]=$0 }
  END{
    f59=0; f202=0
    for(i=1;i<=n;i++){ if(!f59 && ip[i] ~ /^59\.43\./) f59=i; if(!f202 && ip[i] ~ /^202\.97\./) f202=i }
    # 到达国内:出现省网 ASN / CHINANET-省份标签,或最后一个应答跳之后不再是 *
    arr=0; for(i=1;i<=n;i++) if(ln[i] ~ /AS4812|AS4811|AS4813|AS4816|AS4847|AS17[0-9][0-9][0-9]|AS38283|AS58466|AS23724|\[CHINANET-[A-Z][A-Z]\]/) arr=1
    if(!f59){ if(f202) print "163|40"; else print ""; exit }
    if(!f202){ print (arr ? "CN2 GIA|100" : "CN2 GIA(待核,路径未到国内)|75"); exit }
    if(f202 < f59){ print "CN2 GT|80"; exit }
    prev=0; for(i=f202-1;i>=1;i--) if(ip[i] != "*"){ prev=i; break }
    if(ip[prev] ~ /^59\.43\.24[4-6]\./ || ln[prev] ~ /CN2->163/){ print "CN2 GT|80"; exit }
    n59=0; ic=0; last59=0
    for(i=1;i<f202;i++) if(ip[i] ~ /^59\.43\./){ n59++; last59=i; if(ln[i] ~ /[[:space:]]I-C[[:space:]]/) ic=1 }
    gap=0; for(i=last59+1;i<f202;i++) if(ip[i]=="*") gap=1
    if(ic){ print "CN2 GIA|100"; exit }
    if(n59>=2){ print (gap ? "CN2 GIA(待核)|100" : "CN2 GIA|100"); exit }
    print "CN2 GT(待核)|80"
  }' <<<"$1"; }

declare -A CNAME=( [ct]=电信 [cu]=联通 [cm]=移动 )
grade_line(){ # $1 carrier(ct/cu/cm)  $2 path-text  → echo "等级名|分数"
  local c="$1" p="$2" r
  case "$c" in
    ct) r=$(ct_cross "$p")
        if [ -n "$r" ]; then echo "电信 $r"
        elif grep -q 'AS23764' <<<"$p"; then echo "电信 CTGNet|90"
        elif grep -qE 'AS4809' <<<"$p"; then echo "电信 CN2(未明)|75"
        elif grep -qE 'AS4134|AS4812|AS4811|CHINANET' <<<"$p"; then echo "电信 普通(无CN2,借道)|40"
        else echo "电信 未识别|30"; fi;;
    cu) if grep -qE 'AS9929' <<<"$p"; then echo "联通 9929|100"
        elif grep -qE 'AS10099' <<<"$p"; then echo "联通 CUG|90"
        elif grep -qE 'AS4837' <<<"$p"; then echo "联通 4837|50"
        else echo "联通 未识别|30"; fi;;
    cm) if grep -qE 'AS58807' <<<"$p"; then echo "移动 CMIN2|90"
        elif grep -qE 'AS58453' <<<"$p"; then echo "移动 CMI|60"
        elif grep -qE 'AS9808|AS56040' <<<"$p"; then echo "移动 普通|45"
        else echo "移动 未识别|30"; fi;;
  esac
}
# 按跨境段判线(主口径):路径上第一个国内骨干 ASN = 跨境承载方。借他网跨境扣 10。
grade_xb(){ # $1 carrier  $2 path → "线路名|分数"
  local c="$1" p="$2" first own name sc r
  # AS10099 是联通海外(CUG)POP,入境看它之后接 9929 还是 4837
  first=$(grep -oE 'AS(4809|4134|23764|9929|10099|4837|58807|58453|9808)([^0-9]|$)' <<<"$p" | grep -oE 'AS[0-9]+' | grep -v '^AS10099$' | head -1)
  [ -z "$first" ] && grep -q 'AS10099' <<<"$p" && first=AS10099
  # nexttrace 对 59.43 跳的 ASN 常显示 *,只靠 IP 前缀也要认出电信
  [ -z "$first" ] && grep -qE '(^|[[:space:]])(59\.43|202\.97)\.' <<<"$p" && first=AS4809
  case "$first" in
    AS4809|AS4134)
      r=$(ct_cross "$p")
      if [ -z "$r" ]; then if grep -q 'AS4809' <<<"$p"; then r="CN2(未明)|75"; else r="163|40"; fi; fi
      name=${r%|*}; sc=${r##*|}; own=ct;;
    AS23764)
      r=$(ct_cross "$p")
      case "$r" in *GT*|163*) name="CTGNet→${r%|*}"; sc=80;; *) name="CTGNet"; sc=90;; esac; own=ct;;
    AS9929)  name="9929"; sc=100; own=cu;;
    AS10099) name="CUG";  sc=90;  own=cu;;
    AS4837)  name="4837"; sc=50;  own=cu;;
    AS58807) name="CMIN2"; sc=90; own=cm;;
    AS58453) name="CMI";  sc=60;  own=cm;;
    AS9808)  name="CMNET"; sc=45; own=cm;;
    *) r=$(grade_line "$c" "$p"); echo "${r#* }"; return;;
  esac
  if [ "$own" != "$c" ]; then sc=$((sc-10)); name="借${CNAME[$own]} $name"; fi
  echo "$name|$sc"; }

# ---------- 解锁结果分类(字符串取自 lmc999 check.sh) ----------
# yes=完整解锁 / part=部分(Netflix 仅自制剧、ChatGPT 仅 App 或仅网页)/ no / unk(失败、未知、未覆盖)
unlock_class(){
  case "$1" in
    [Yy]es*) echo yes;;
    Originals*|*"Only Available"*) echo part;;
    "IPv6 Is Not"*|Failed*|Unknown*|"") echo unk;;
    [Nn]o*|Unsupported*|Not*|Banned*|"Available For"*) echo no;;
    *) echo unk;;
  esac; }
unlock_pts(){ case "$1" in yes) echo 1;; part) echo 0.5;; no) echo 0;; *) echo "";; esac; }

# ---------- JSON 数值:NA/空 → null ----------
num_or_null(){ awk -v v="$1" 'BEGIN{ if(v ~ /^-?[0-9]+(\.[0-9]+)?$/) print v; else print "null" }'; }

# ---------- 国际互联 TCP 握手 → 分(只对就近边缘的 CDN/任播目标计分) ----------
site_score(){ awk -v r="$1" 'BEGIN{ if(r=="NA"||r==""){print 0;exit} s=100-(r-5)*80/195; if(s>100)s=100; if(s<20)s=20; printf "%.0f",s }'; }

# ---------- 藏路由:单运营商判定 ----------
# $1 小包 rtt $2 小包丢 $3 中包 rtt $4 中包丢 $5 大包 rtt $6 大包丢 $7 icmp-only(1/0)
# 每档 30 包,丢包差 >10 个百分点(≥3 包)才算额外丢包。输出 "分|说明";带负载 SYN 全部被丢 → NA(防火墙丢弃,无法判定,不扣分)
auth_eval(){ awk -v sr="$1" -v sl="$2" -v mr="$3" -v ml="$4" -v br="$5" -v bl="$6" -v io="$7" 'BEGIN{
  if(sr==0){ print "NA|锚点 TCP 不可达"; exit }
  if(bl>=90 && ml>=90){ print "NA|带负载 SYN 被丢弃(防火墙),大小包无法判定"; exit }
  if(bl>=90){ br=mr; bl=ml; note="大包被丢弃,按中包判定;" }
  s=100
  if(br>0 && br/sr>1.5 && br-sr>20){ s-=35; note=note "大包 RTT 显著高于小包;" }
  if(sl>=5) note=note "小包丢包 " sl "%,丢包差不判定;"
  else if(bl-sl>10){ s-=25; note=note "大包额外丢包 >10 个百分点;" }
  if(io==1){ s-=30; note=note "精品线仅 ICMP 可见、TCP 走普通线路;" }
  if(s<0)s=0
  if(s==100 && note !~ /劣化|丢包 >|ICMP/) note=note "未见藏路由迹象"
  print s "|" note }'; }

# =============================================================================
#  评分:只读原始事实 facts(JSON),正式运行与 --rescore 共用同一条路径
#  facts 字段:routes[{prov,c,name,score}] / auth{ct,cu,cm} / speed[{node,status,up,down,rt,...}]
#             speed_expected / intl[{name,tcp,ok,scored}] / unlock{ran,lmc_ok,map} / profile
#  结果写全局变量 TOTAL ROUTE_SCORE SPEED_SCORE AUTH_SCORE INTL_SCORE UNLOCK_SCORE CARRIERS_JSON WEIGHTS_JSON SCORE_NOTE
#  $1 facts 文件  $2 角色  $3 评分表追加到的 md 文件  $4 quiet=1 时不打印终端
# =============================================================================
declare -A UL=( [ChatGPT]=4 [Claude]=4 ["Google Gemini"]=3 [Netflix]=3 ["Disney+"]=3 ["YouTube Premium"]=2 ["Amazon Prime Video"]=2 )
UL_ORDER=(ChatGPT Claude "Google Gemini" Netflix "Disney+" "YouTube Premium" "Amazon Prime Video")
# 评分与合并共用同一份预期节点清单。重复行存在歧义,该节点保留为缺测。
SPEED_JQ='
  def nonnegative: type == "number" and . >= 0;
  def observed: .status == "failed" or (.up | nonnegative);
  def has_rt: (.rt | nonnegative and . <= 100);
  def hit: .status == "failed" or ((.up | nonnegative) and .up < 50) or (has_rt and .rt >= 5);
  def rank_sample: .status == "failed" or
    (observed and has_rt and (.down_status == "failed" or (.down | nonnegative)));
  def rank_ready: length == 9 and all(.[]; rank_sample);
  def samples:
    . as $f | [(.speed_provinces // "bj,gd,sh" | split(",") | unique[]) as $p
      | {bj:"北京",gd:"广东",sh:"上海"}[$p] | select(. != null)
      | (. + ("电信","联通","移动")) as $node
      | [$f.speed[]? | select(.node == $node)] as $matches
      | if ($matches|length) == 1 then $matches[0] else {node:$node,status:"missing"} end
      | if .status=="missing" or .status=="failed" or (.up|nonnegative|not) then .up=null else . end
      | if .down_status=="missing" or .down_status=="failed" or (.down|nonnegative|not) then .down=null else . end
      | if has_rt then . else .rt=null end];'
compute_scores(){
  local F="$1" role="$2" md="$3" quiet="${4:-0}" c k E rows
  say(){ [ "$quiet" = 1 ] || printf '%s\n' "$*"; }
  local samples rank_ready
  samples=$(jq -c "$SPEED_JQ"' samples' "$F") || return 1
  E=$(jq 'length / 3' <<<"$samples")
  rank_ready=$(jq "$SPEED_JQ"' rank_ready' <<<"$samples")
  rows=$(jq -r '.[] | "\(.node) \(.rt // "-") \(if .status=="failed" then "failed" else (.up // "-") end) \(if .down_status=="failed" then "failed" else (.down // "-") end)"' <<<"$samples")
  declare -gA S_OK S_FAIL S_MISS S_SU S_SD S_SR S_MN S_MX LINE_OF
  while read -r k ok fl ms su sd sr mn mx; do
    S_OK[$k]=$ok; S_FAIL[$k]=$fl; S_MISS[$k]=$ms; S_SU[$k]=$su; S_SD[$k]=$sd; S_SR[$k]=$sr; S_MN[$k]=$mn; S_MX[$k]=$mx
  done < <(printf '%s\n' "$rows" | grep . | speed_agg "$E")
  for c in ct cu cm; do LINE_OF[$c]=$(jq -r --arg c "$c" '.routes[]? | select(.c==$c) | .score' "$F" | int_mean); done
  local line_all; line_all=$(jq -r '.routes[]?.score' "$F" | int_mean)
  SPEED_SCORE=$(printf '%s\n' "$rows" | grep . | speed_all_pts); [ -n "$SPEED_SCORE" ] || SPEED_SCORE=NA
  ROUTE_SCORE=$(blend73 "$line_all" "$SPEED_SCORE")
  AUTH_SCORE=$(jq -r '[.auth // {} | .[] | numbers] | if length==0 then "NA" else min end' "$F")
  INTL_SCORE=$(jq -r 'if (.intl // [] | map(select(.scored)) | length) > 0 then "x" else (.intl_fixed // "NA") end' "$F")
  if [ "$INTL_SCORE" = x ]; then
    INTL_SCORE=$(jq -r '.intl[] | select(.scored) | "\(.ok) \(.tcp // "NA")"' "$F" | while read -r ok tcp; do
      if [ "$ok" -lt 2 ]; then echo 0; else site_score "$tcp"; echo; fi; done | int_mean)
  fi
  UNLOCK_SCORE=NA; local tot=0 got=0 wall=0 st w pts
  if [ "$(jq -r '.unlock.ran // false' "$F")" = true ]; then
    for k in "${UL_ORDER[@]}"; do
      w=${UL[$k]}; wall=$((wall+w)); st=$(jq -r --arg k "$k" '.unlock.map[$k] // "unk"' "$F"); pts=$(unlock_pts "$st")
      if [ -n "$pts" ]; then tot=$((tot+w)); got=$(awk -v g="$got" -v p="$pts" -v w="$w" 'BEGIN{print g+p*w}'); fi
    done
    if [ "$(jq -r '.unlock.lmc_ok // false' "$F")" = true ] && [ $((tot*2)) -ge "$wall" ] && [ "$tot" -gt 0 ]; then
      UNLOCK_SCORE=$(awk -v g="$got" -v t="$tot" 'BEGIN{printf "%.0f", g*100/t}'); fi
  fi
  UNLOCK_GOT=$got; UNLOCK_TOT=$tot; UNLOCK_WALL=$wall
  CARRIERS_JSON='{}'; WEIGHTS_JSON='{}'; SCORE_NOTE=""
  if [ "$role" = relay ]; then
    { echo; echo "## 评分"; echo "| 运营商 | 测速覆盖 | 回程速度 | 线路等级 | 回程重传 | 去程速度 | 封顶 | 得分 |"; echo "|---|---|---|---|---|---|---|---|"; } >> "$md"
    local tsum=0 tn=0 full=1 line pen a su sd sr got_n covs mn mx cap sc capshow scs
    for c in ct cu cm; do
      line=${LINE_OF[$c]}
      pen=0; a=$(jq -r --arg c "$c" '.auth[$c] // "NA"' "$F"); [ "$a" != NA ] && [ "$a" -lt 100 ] && pen=20
      su=${S_SU[$c]:-NA}; sd=${S_SD[$c]:-NA}; sr=${S_SR[$c]:-NA}
      got_n=$(( ${S_OK[$c]:-0} + ${S_FAIL[$c]:-0} )); covs="$got_n/$E"; [ "${S_FAIL[$c]:-0}" -gt 0 ] && covs="$covs(失败 ${S_FAIL[$c]})"
      [ "$got_n" -lt "$E" ] && full=0
      mn=${S_MN[$c]:-NA}; mx=${S_MX[$c]:-NA}
      cap=$(cap_of "$([ "$mn" = NA ] || echo "$mn")" "$([ "$mx" = NA ] && echo 0 || echo "$mx")")
      [ "$mn" = NA ] && cap=100
      sc=$(relay_score "$su" "$line" "$sr" "$sd" "$pen" "$cap")
      capshow=$([ "$cap" -lt 100 ] && echo "$cap(最差 $mn Mbps / $mx%)" || echo "/")
      if [ "$sc" = NA ]; then scs="无测速,线路等级 $line"; else scs="**$sc**"; fi
      [ "$quiet" = 1 ] || printf '  %-4s 覆盖 %-4s 回程 %-3s 线路 %-3s 重传 %-3s 去程 %-3s 封顶 %-4s 藏路由 %-3s → %s%s%s\n' "${CNAME[$c]}" "$covs" "$su" "$line" "$sr" "$sd" "$cap" "-$pen" "$C_B" "$sc" "$C_N"
      echo "| ${CNAME[$c]} | $covs | $su | $line | $sr | $sd | $capshow | $scs |" >> "$md"
      CARRIERS_JSON=$(jq -c --arg k "$c" --argjson s "$(num_or_null "$sc")" --argjson l "$(num_or_null "$line")" --argjson u "$(num_or_null "$su")" \
        --argjson ok "${S_OK[$c]:-0}" --argjson fl "${S_FAIL[$c]:-0}" --argjson e "$E" \
        --argjson r "$(num_or_null "$sr")" --argjson d "$(num_or_null "$sd")" --argjson cap "$cap" --argjson p "$pen" \
        --argjson a "$(num_or_null "$a")" --argjson mn "$(num_or_null "$mn")" --argjson mx "$(num_or_null "$mx")" \
        '. + {($k):{score:$s,line:$l,up_pts:$u,rt_pts:$r,down_pts:$d,cap:$cap,auth_penalty:$p,authenticity:$a,speed_ok:$ok,speed_failed:$fl,speed_expected:$e,worst_up:$mn,worst_rt:$mx}}' <<<"$CARRIERS_JSON")
      [ "$sc" = NA ] || { tsum=$((tsum+sc)); tn=$((tn+1)); }
    done
    # 北上广九个节点的测速指标齐全才出三网平均
    if [ "$tn" = 3 ] && [ "$rank_ready" = true ]; then TOTAL=$(( (tsum + 1)/3 )); else TOTAL=NA; fi
    [ "$rank_ready" = true ] || SCORE_NOTE="北上广三网测速指标不全,不出三网平均"
    [ "$full" = 1 ] || SCORE_NOTE="测速覆盖不全,跨机排名前先补测"
    [ "$E" -lt 3 ] && SCORE_NOTE="${SCORE_NOTE:+$SCORE_NOTE;}每网只测 $E 个节点,不参与跨机排名"
    echo "- 回程速度 50% + 线路等级 30% + 回程重传 10% + 去程速度 10%;藏路由每网 -20;最差节点回程 <50 Mbps 或重传 ≥5% 封顶 40,<100 Mbps 或 ≥2% 封顶 60;某网无测速只发线路等级。三网平均 $TOTAL${SCORE_NOTE:+($SCORE_NOTE)};评分版本 $SCORING_VERSION" >> "$md"
    [ "$quiet" = 1 ] || printf '\n  %s三网平均:%s / 100%s\n' "$C_B" "$TOTAL" "$C_N"
    WEIGHTS_JSON='{"up":50,"line":30,"rt":10,"down":10}'
  else
    local WR WA WI WU wsum=0 sum=0 ew
    case "$role" in exit) WR=15; WA=10; WI=35; WU=40;; *) WR=35; WA=25; WI=20; WU=20;; esac
    declare -A DIMV=( [route]="$ROUTE_SCORE" [authenticity]="$AUTH_SCORE" [intl]="$INTL_SCORE" [unlock]="$UNLOCK_SCORE" )
    declare -A DIMW=( [route]=$WR [authenticity]=$WA [intl]=$WI [unlock]=$WU )
    for k in route authenticity intl unlock; do [ "${DIMV[$k]}" = NA ] || wsum=$((wsum+${DIMW[$k]})); done
    for k in route authenticity intl unlock; do
      if [ "${DIMV[$k]}" = NA ] || [ "$wsum" = 0 ]; then ew=0; else
        ew=$(awk -v w="${DIMW[$k]}" -v s="$wsum" 'BEGIN{printf "%.1f", w*100/s}')
        sum=$(awk -v s="$sum" -v w="${DIMW[$k]}" -v v="${DIMV[$k]}" 'BEGIN{print s+w*v}'); fi
      WEIGHTS_JSON=$(jq -c --arg k "$k" --argjson w "$ew" '. + {($k):$w}' <<<"$WEIGHTS_JSON")
    done
    TOTAL=$(awk -v s="$sum" -v w="$wsum" 'BEGIN{print (w>0)?int(s/w+0.5):"NA"}')
    # 速度档没跑国际互联与解锁,综合分只剩回程与真实性,换角色口径后不可比
    if [ "$(jq -r '.profile // "full"' "$F")" = speed ]; then TOTAL=NA; SCORE_NOTE="速度档只测回程与测速,不出综合分"; fi
    ewof(){ jq -r --arg k "$1" '.[$k]' <<<"$WEIGHTS_JSON"; }
    bar(){ awk -v v="$1" 'BEGIN{ if(v !~ /^[0-9]/){print "(无数据)";exit} n=int(v/5);s="";for(i=0;i<20;i++)s=s (i<n?"█":"·");print s}'; }
    if [ "$quiet" != 1 ]; then
      printf '  %-10s %3s  %-20s %s%%\n' "回程线路" "$ROUTE_SCORE" "$(bar "$ROUTE_SCORE")" "$(ewof route)"
      printf '  %-10s %3s  %-20s %s%%\n' "真实性"   "$AUTH_SCORE"  "$(bar "$AUTH_SCORE")" "$(ewof authenticity)"
      printf '  %-10s %3s  %-20s %s%%\n' "国际互联" "$INTL_SCORE"  "$(bar "$INTL_SCORE")" "$(ewof intl)"
      printf '  %-10s %3s  %-20s %s%%\n' "解锁"     "$UNLOCK_SCORE" "$(bar "$UNLOCK_SCORE")" "$(ewof unlock)"
      printf '\n  %s综合(%s 口径):%s / 100%s%s\n' "$C_B" "$role" "$TOTAL" "$C_N" "${SCORE_NOTE:+ ($SCORE_NOTE)}"
    fi
    { echo; echo "## 评分"; echo "| 维度 | 分 | 实际权重 % |"; echo "|---|---|---|";
      echo "| 回程线路(线路 70% + 测速 $SPEED_SCORE 30%) | $ROUTE_SCORE | $(ewof route) |"; echo "| 真实性(藏路由,三网最低) | $AUTH_SCORE | $(ewof authenticity) |";
      echo "| 国际互联 | $INTL_SCORE | $(ewof intl) |"; echo "| 解锁 | $UNLOCK_SCORE | $(ewof unlock) |";
      echo "| **综合** | **$TOTAL** | |"; echo "- 名义权重 回程 $WR / 真实性 $WA / 国际 $WI / 解锁 $WU;缺数据维度剔除后归一。IP 质量与性能不计分。评分版本 $SCORING_VERSION${SCORE_NOTE:+;$SCORE_NOTE}"; } >> "$md"
  fi
}

# =============================================================================
#  --selftest:夹具来自真实 nexttrace 输出(搬瓦工 MegaBox PRO,11 月)与 lmc999 源码字符串
# =============================================================================
if [ "$MODE" = selftest ]; then
  pass=0; fail=0
  t(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); printf 'FAIL %s\n  期望:%s\n  实际:%s\n' "$1" "$3" "$2"; fi; }
  GZ_GIA='5   218.30.48.142   AS4134   [CHINANET-US]    美国 加利福尼亚州 洛杉矶  en.chinatelecom.com.cn
6   218.30.48.141   AS4134   [CHINANET-US]    美国 加利福尼亚州 洛杉矶  en.chinatelecom.com.cn
7   59.43.189.41    *        [CN2-BackBone]   中国 广东 广州  chinatelecom.cn  电信
8   *
9   59.43.16.181    *        [CN2-BackBone]   中国 广东 广州  chinatelecom.cn  电信
10  202.97.43.81    AS4134   [CHINANET-BB]    中国 广东 广州  en.chinatelecom.com.cn  电信
12  119.147.167.190 AS4134   [CHINANET-GD]    中国 广东 广州  en.chinatelecom.com.cn  电信'
  SC_GIA='5   218.30.48.142   AS4134   [CHINANET-US]    美国 加利福尼亚州 洛杉矶  en.chinatelecom.com.cn
7   59.43.246.113   *        [CN2-Global]     中国 北京市   chinatelecom.cn  电信
8   *
9   59.43.159.97    *        [CN2-BackBone]   中国 上海  I-C chinatelecom.cn  电信
10  *
11  202.97.23.154   AS4134   [CHINANET-BB]    中国 四川省 成都市  en.chinatelecom.com.cn
12  139.206.135.30  AS38283  [APNIC-ERX]      中国 四川 绵阳市  sc.189.cn  电信'
  SH_GIA='5   218.30.48.142   AS4134   [CHINANET-US]    美国 加利福尼亚州 洛杉矶  en.chinatelecom.com.cn
7   59.43.182.81    *        [CN2-BackBone]   中国 上海  X-I chinatelecom.cn  电信
9   101.95.88.10    AS4812   [CHINANET-SH]    中国 上海  chinatelecom.cn  电信'
  # 以下 GT/163 夹具按 references/workflow.md 3.1 节判据构造(真机 GT 样本待补)
  GT_245='4   59.43.187.62    *        [CN2-BackBone]   美国 加利福尼亚州 洛杉矶  chinatelecom.cn
5   59.43.182.65    *        [CN2-BackBone]   中国 上海  X-I chinatelecom.cn
6   59.43.245.118   *        [CN2-Global]     中国 上海  CN2->163 chinatelecom.cn
7   202.97.12.41    AS4134   [CHINANET-BB]    中国 上海  chinatelecom.cn'
  GT_XI='4   59.43.187.62    *        [CN2-BackBone]   美国 加利福尼亚州 洛杉矶  chinatelecom.cn
5   *
6   202.97.12.41    AS4134   [CHINANET-BB]    中国 上海  chinatelecom.cn'
  GT_ORDER='4   202.97.50.1     AS4134   [CHINANET-BB]    中国 上海
6   59.43.130.9     *        [CN2-BackBone]   中国 上海  I-C'
  L163='4   218.30.48.142   AS4134   [CHINANET-US]    美国
6   202.97.12.41    AS4134   [CHINANET-BB]    中国 上海'
  CTG='3   69.194.171.1    AS23764  [CTGNET]         美国 加利福尼亚州 洛杉矶
5   59.43.182.65    *        [CN2-BackBone]   中国 上海  X-I chinatelecom.cn'
  t "广州 GIA"       "$(grade_xb ct "$GZ_GIA")"  "CN2 GIA|100"
  t "四川 GIA"       "$(grade_xb ct "$SC_GIA")"  "CN2 GIA|100"
  t "上海 GIA"       "$(grade_xb ct "$SH_GIA")"  "CN2 GIA|100"
  t "GT 经 245"      "$(grade_xb ct "$GT_245")"  "CN2 GT|80"
  t "GT 单跳 59.43"  "$(grade_xb ct "$GT_XI")"   "CN2 GT(待核)|80"
  t "GT 202 在前"    "$(grade_xb ct "$GT_ORDER")" "CN2 GT|80"
  t "163"            "$(grade_xb ct "$L163")"    "163|40"
  t "CTGNet"         "$(grade_xb ct "$CTG")"     "CTGNet|90"
  t "联通借电信 GIA" "$(grade_xb cu "$SC_GIA")"  "借电信 CN2 GIA|90"
  t "AS4809 无 IP"    "$(grade_xb ct "3  1.2.3.4  AS4809  [CN2]  美国")" "CN2(未明)|75"
  t "59.43 后截断"    "$(grade_xb ct "4  59.43.187.62  *  [CN2-BackBone]  美国
5  *
6  *")" "CN2 GIA(待核,路径未到国内)|75"
  t "sp_pts 非数字"   "$(sp_pts abc)" "0"
  t "lvl 非数字"      "$(lvl_speed abc)" "r"
  t "联通 9929"      "$(grade_xb cu "3  218.105.2.1  AS9929  [CUII]  中国 上海")" "9929|100"
  for s in "Yes (Region: US)|yes" "Originals Only|part" "No (Only Available with Mobile APP)|part" "Failed (Network Connection)|unk" \
           "Unknown (403)|unk" "No|no" "No (IP Banned By Disney+)|no" "Available For [Disney+ JP] Soon|no" "IPv6 Is Not Currently Supported|unk" "|unk" "[LAX17S65] in [Los Angeles, CA]|unk"; do
    t "解锁 ${s%|*}" "$(unlock_class "${s%|*}")" "${s##*|}"
  done
  t "mark 偏弱无第三参" "$(mark y 120)" "120"
  t "mark 偏弱 b"       "$(mark y 120 b)" "**120**"
  t "mark 差"           "$(mark r 30)" "**30** ↓"
  t "num NA"            "$(num_or_null NA)" "null"
  t "num 53"            "$(num_or_null 53)" "53"
  t "红线 移动 15/7.54" "$(cap_of 15 7.54)" "40"
  # 回归:缺测不能比测出差值得分更高(11-26 审查复现 40→100)
  t "缺测 → NA"         "$(relay_score NA 100 NA NA 0 100)" "NA"
  t "单节点差值 ≤40"   "$(relay_score "$(sp_pts 15)" 100 "$(rt_pts 7.54)" "$(sp_pts 15)" 0 "$(cap_of 15 7.54)")" "37"
  AGG=$(printf '%s\n' "北京移动 7.54 15 20" "上海移动 failed 80 -" "广东移动 - - -" "北京联通 0 500 200" "上海联通 0.1 failed 10" | speed_agg)
  t "聚合 移动"   "$(grep '^cm' <<<"$AGG")" "cm 2 0 1 33 16 0 15 7.54"
  t "聚合 联通"   "$(grep '^cu' <<<"$AGG")" "cu 1 1 1 50 44 90 0 0.1"
  t "聚合 电信缺" "$(grep '^ct' <<<"$AGG")" "ct 0 0 3 NA NA NA NA NA"
  t "重传缺 → 归一" "$(relay_score 100 100 NA 100 0 100)" "100"
  t "红线 64/4.11"      "$(cap_of 64 4.11)" "60"
  t "红线 正常"         "$(cap_of 383 0.01)" "100"
  t "藏路由 正常"       "$(auth_eval 170 0 171 0 172 0 0)" "100|未见藏路由迹象"
  t "藏路由 高基线丢包" "$(auth_eval 65 13 55 26 43 33 0)" "100|小包丢包 13%,丢包差不判定;未见藏路由迹象"
  t "藏路由 大包被丢"   "$(auth_eval 170 0 171 0 0 100 0)" "100|大包被丢弃,按中包判定;未见藏路由迹象"
  t "藏路由 全丢"       "$(auth_eval 170 0 0 100 0 100 0)" "NA|带负载 SYN 被丢弃(防火墙),大小包无法判定"
  t "藏路由 劣化"       "$(auth_eval 50 0 120 0 180 20 0)" "40|大包 RTT 显著高于小包;大包额外丢包 >10 个百分点;"
  t "藏路由 ICMP 优化"  "$(auth_eval 170 0 171 0 172 0 1)" "70|精品线仅 ICMP 可见、TCP 走普通线路;"
  t "藏路由 不可达"     "$(auth_eval 0 100 0 100 0 100 0)" "NA|锚点 TCP 不可达"
  # s4:线路缺测剔除归一,不再按 30 分计
  t "线路 NA 归一"      "$(relay_score 60 NA 100 60 0 100)" "66"
  t "聚合 预期 1"       "$(printf '%s\n' "上海电信 0.1 300 100" | speed_agg 1 | grep '^ct')" "ct 1 0 0 92 60 80 300 0.1"
  t "聚合 预期 1 缺"    "$(printf '%s\n' "上海电信 0.1 300 100" | speed_agg 1 | grep '^cu')" "cu 0 0 1 NA NA NA NA NA"
  # 回归:exit/both 测速分曾跳过 failed 节点(缺测抬分),且用线性刻度;s4 统一 failed 记 0、对数刻度
  t "全网测速 failed 记 0" "$(printf '%s\n' "北京电信 0 200 100" "上海电信 0 failed -" "广东电信 - - -" | speed_all_pts)" "40"
  t "全网测速 无数据"   "$(printf '%s\n' "广东电信 - - -" | speed_all_pts)" "NA"
  t "合成 70/30"        "$(blend73 100 60)" "88"
  t "合成 测速缺"       "$(blend73 90 NA)" "90"
  t "合成 都缺"         "$(blend73 NA NA)" "NA"
  t "均值 空"           "$(printf '' | int_mean)" "NA"
  t "均值 整除"         "$(printf '%s\n' 100 90 75 | int_mean)" "88"
  t "北京 21:00 晚高峰" "$(cn_window 1795870800)" "peak"
  t "北京 23:00 窗外"   "$(cn_window 1795878000)" "offpeak"
  t "北京 19:59 窗外"   "$(cn_window 1795867140)" "offpeak"
  t "北京时间格式"      "$(cn_time 1795870800)" "2026-11-28 21:00"
  if command -v jq >/dev/null 2>&1; then
    j=$(jq -n --argjson a "$(num_or_null NA)" --argjson b "$(num_or_null 61)" '{a:$a,b:$b}' -c)
    t "JSON NA→null" "$j" '{"a":null,"b":61}'
    # 评分端到端:facts → compute_scores(正式运行与 --rescore 同一路径)
    ft=$(mktemp); md=$(mktemp)
    cat > "$ft" <<'JSON'
{"routes":[{"prov":"bj","c":"ct","name":"CN2 GIA","score":100},{"prov":"sh","c":"ct","name":"CN2 GIA","score":100},
 {"prov":"bj","c":"cu","name":"9929","score":100},{"prov":"bj","c":"cm","name":"CMI","score":60}],
 "auth":{"ct":100,"cu":100,"cm":null},
 "speed":[{"node":"北京电信","status":"ok","up":400,"down":400,"rt":0.05},{"node":"上海电信","status":"ok","up":400,"down":400,"rt":0.05},{"node":"广东电信","status":"ok","up":400,"down":400,"rt":0.05},
  {"node":"北京联通","status":"ok","up":200,"down":100,"rt":0.5},{"node":"上海联通","status":"failed","up":null,"down":null,"rt":null},{"node":"广东联通","status":"ok","up":200,"down":100,"rt":0.5},
  {"node":"北京移动","status":"missing","up":null,"down":null,"rt":null}],
 "speed_expected":3,"intl":[{"name":"A","tcp":5,"ok":3,"scored":true},{"name":"B","tcp":200,"ok":1,"scored":true},{"name":"G","tcp":150,"ok":3,"scored":false}],
 "unlock":{"ran":true,"lmc_ok":true,"map":{"ChatGPT":"yes","Claude":"no","Google Gemini":"yes","Netflix":"part","Disney+":"unk","YouTube Premium":"yes","Amazon Prime Video":"yes"}},"profile":"full"}
JSON
    compute_scores "$ft" relay "$md" 1
    t "端到端 电信"     "$(jq -c '.ct|[.score,.cap,.speed_ok]' <<<"$CARRIERS_JSON")" "[100,100,3]"
    t "端到端 联通失败" "$(jq -c '.cu|[.score,.cap,.speed_failed,.worst_up]' <<<"$CARRIERS_JSON")" "[40,40,1,0]"
    t "端到端 移动缺测" "$(jq -c '.cm|[.score,.line,.speed_ok]' <<<"$CARRIERS_JSON")" "[null,60,0]"
    t "端到端 三网平均" "$TOTAL" "NA"
    t "端到端 国际互联" "$INTL_SCORE" "50"
    t "端到端 解锁"     "$UNLOCK_SCORE" "69"
    compute_scores "$ft" exit "$md" 1
    t "端到端 exit 总分" "$TOTAL|$ROUTE_SCORE|$SPEED_SCORE|$AUTH_SCORE" "68|86|77|100"
    jq '.profile="speed" | .intl=[] | .unlock.ran=false' "$ft" > "$ft.2"; compute_scores "$ft.2" both "$md" 1
    t "端到端 速度档不出综合" "$TOTAL|$INTL_SCORE|$UNLOCK_SCORE" "NA|NA|NA"
    # 回归:去程 failed 曾在 facts 里变成 null(缺数),s4 保留 failed 记 0
    jq '.speed=[{"node":"北京联通","status":"ok","down_status":"ok","up":200,"down":200,"rt":0.05},{"node":"上海联通","status":"ok","down_status":"failed","up":200,"down":null,"rt":0.05},{"node":"广东联通","status":"ok","down_status":"ok","up":200,"down":200,"rt":0.05}]' "$ft" > "$ft.3"
    compute_scores "$ft.3" relay "$md" 1
    t "端到端 去程 failed 记 0" "$(jq -c '.cu|[.down_pts,.speed_ok]' <<<"$CARRIERS_JSON")" "[53,3]"
    rm -f "$ft" "$ft.2" "$ft.3" "$md"
  fi
  printf '自检:通过 %d,失败 %d\n' "$pass" "$fail"
  [ "$fail" = 0 ]; exit $?
fi

# =============================================================================
#  --merge:合并多次运行(调优前 / 调优后 / 晚高峰)
# =============================================================================
# =============================================================================
#  --longflow <秒>:家宽端 ↔ 本机长流(同端点、同方向)
#  本机开一次性 iperf3 服务端,每秒用 ss 采样数据连接的 tcp_info:
#  minrtt(该连接见过的最小 RTT,≈ 路径基础 RTT)作基线,平滑 rtt 作流内 RTT,另记重传。
#  两者同一对端点,差值才能说明“建连后劣化/排队”。
# =============================================================================
# 只从 iperf3 的单流分段行导出吞吐。保留短尾段的时间边界，汇总时单列。
flow_intervals(){
  LC_ALL=C awk '
    BEGIN { OFS="\t"; print "start_s","end_s","mbps" }
    /^\[SUM\]/ { multi=1; next }
    /^\[ *[0-9]+\]/ && !/sender|receiver|omitted/ {
      id=$0; sub(/^\[ */,"",id); sub(/\].*$/,"",id)
      sub(/^\[ *[0-9]+\][[:space:]]*/,"")
      if ($2!="sec" || $6!="Mbits/sec" || $5!~/^[0-9]+([.][0-9]+)?$/) next
      if ($1!~/^[0-9]+([.][0-9]+)?-[0-9]+([.][0-9]+)?$/) next
      split($1,t,"-"); if (t[2]+0<=t[1]+0) next
      if (stream!="" && stream!=id) multi=1
      stream=id; print t[1],t[2],$5; n++
    }
    END { if (!n || multi) exit 1 }' "$1"
}
if [ "$MODE" = longflow ]; then
  port=5201; case "$LONGFLOW" in *:*) port=${LONGFLOW#*:}; LONGFLOW=${LONGFLOW%%:*};; esac
  [[ "$LONGFLOW" =~ ^[0-9]+$ ]] && [ "$LONGFLOW" -ge 10 ] && [[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || { echo "用法:--longflow <秒>[:端口],秒数 ≥10，端口 1–65535"; exit 1; }
  command -v iperf3 >/dev/null 2>&1 || { echo "需要 iperf3(Debian: apt install iperf3),测完可卸载"; exit 1; }
  command -v ss >/dev/null 2>&1 || { echo "需要 ss(iproute2)"; exit 1; }
  out=$(mktemp -d "./longflow-$(date +%Y%m%d-%H%M%S)-XXXXXX") || exit 1
  ip4=$(curl -fsSL4 --max-time 8 https://api.ipify.org 2>/dev/null || echo "<本机IP>")
  echo "在对端运行(回程 = 本机 → 对端，加 -R；接入类型：$ACCESS_LABEL)："
  echo "  iperf3 -c $ip4 -p $port -R -t $LONGFLOW"
  echo "去程不加 -R。等待连接（总超时为测量时长加 10 分钟）..."
  LC_ALL=C timeout "$((600 + 10#$LONGFLOW))" iperf3 -s -1 -f m -i 1 -p "$port" > "$out/iperf3-server.txt" 2>&1 &
  ipid=$!
  : > "$out/ss.txt"
  while kill -0 "$ipid" 2>/dev/null; do
    ss -tinH state established "( sport = :$port )" 2>/dev/null | awk -v t="$(date +%s)" '
      $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { peer=$4; next }
      { rtt=""; rx=""; if(match($0,/ rtt:[0-9.]+/)) rtt=substr($0,RSTART+5,RLENGTH-5)
        if(match($0,/bytes_sent:[0-9]+/)) bs=substr($0,RSTART+11,RLENGTH-11); else bs=0
        if(match($0,/bytes_received:[0-9]+/)) br=substr($0,RSTART+15,RLENGTH-15); else br=0
        if(match($0,/retrans:[0-9]+\/[0-9]+/)) rx=substr($0,RSTART+8,RLENGTH-8); else rx="0/0"
        mr=""; if(match($0,/minrtt:[0-9.]+/)) mr=substr($0,RSTART+7,RLENGTH-7)
        if(peer!="" && rtt!="") print t, peer, rtt, bs, br, rx, mr }' >> "$out/ss.txt"
    sleep 1
  done
  if ! wait "$ipid"; then
    echo "iperf3 未完成（超时、监听失败或连接中断），见 $out/iperf3-server.txt" | tee "$out/summary.txt"
    exit 1
  fi
  # 字节最多的连接 = 数据连接。基线用数据连接自身的 minrtt(同一连接、同一端点);
  # 流内 RTT 用每秒采样的平滑 rtt。控制连接几乎空闲,受延迟确认影响,只作参考。(兼容 mawk:不用 asort)
  dpeer=$(awk '{b=$4+$5; if(b>m[$2])m[$2]=b} END{for(p in m) print m[p], p}' "$out/ss.txt" | sort -n | tail -1 | cut -d' ' -f2)
  flow_status=0
  if [ -z "$dpeer" ]; then
    echo "未采到数据连接的 RTT，见 $out/ss.txt" | tee "$out/summary.txt"; flow_status=1
  else
    pct(){ sort -n | awk -v q="$1" '{a[NR]=$1} END{ if(!NR){print "NA";exit} i=int(NR*q+0.5); if(i<1)i=1; if(i>NR)i=NR; print a[i] }'; }
    base=$(awk -v p="$dpeer" '$2==p && $7!=""{print $7}' "$out/ss.txt" | sort -n | head -1)
    med=$(awk -v p="$dpeer" '$2==p{print $3}' "$out/ss.txt" | pct 0.5)
    p90=$(awk -v p="$dpeer" '$2==p{print $3}' "$out/ss.txt" | pct 0.9)
    rx=$(awk -v p="$dpeer" '$2==p{r=$6} END{print r}' "$out/ss.txt")
    ctl=$(awk -v p="$dpeer" '$2!=p{print $3}' "$out/ss.txt" | pct 0.5)
    echo "数据连接:基线 minrtt ${base:-NA} ms · 流内 RTT 中位 $med ms、P90 $p90 ms · 重传 $rx(当前/累计)· 其他连接 RTT 中位 $ctl ms(参考)" | tee "$out/summary.txt"
  fi
  direction=$(awk '/sender[[:space:]]*$/{s=1} /receiver[[:space:]]*$/{r=1}
    END{if(s && !r)print "回程（VPS 发）"; else if(r && !s)print "去程（VPS 收）"; else print "未确认"}' "$out/iperf3-server.txt")
  echo "对端接入类型：$ACCESS_LABEL · 方向：$direction" | tee -a "$out/summary.txt"
  if flow_intervals "$out/iperf3-server.txt" > "$out/intervals.tsv"; then
    awk 'NR>1 {centis=int(($2-$1)*100+0.5); if (centis>=90 && centis<=110) print $3}' "$out/intervals.tsv" | sort -n |
      awk -v total="$(($(wc -l < "$out/intervals.tsv") - 1))" '
        {v[NR]=$1}
        END{if(NR) printf "单流吞吐（Mbps）：最低 %g，中位 %g，最高 %g；约一秒的区间 %d/%d\n",
            v[1], (v[int((NR+1)/2)]+v[int((NR+2)/2)])/2, v[NR], NR,total
          else print "无约一秒的区间，见 intervals.tsv"}' | tee -a "$out/summary.txt"
  else
    rm -f "$out/intervals.tsv"
    echo "单流吞吐分段不可用，见 iperf3-server.txt" | tee -a "$out/summary.txt"
  fi
  grep -E 'sender|receiver' "$out/iperf3-server.txt" | tail -2 | tee -a "$out/summary.txt"
  echo "原始采样:$out/ss.txt(含对端 IP,公开前打码)"
  exit "$flow_status"
fi

# =============================================================================
#  --rescore:用当前评分规则重算(读 score.json 的 facts,与正式运行共用 compute_scores)
#  m3 及更早的记录没有 facts,按旧字段重建:failed 节点在旧记录里是 null,只能当缺数,结果会偏高,会提示
# =============================================================================
if [ "$MODE" = rescore ]; then
  command -v jq >/dev/null 2>&1 || { echo "--rescore 需要 jq"; exit 1; }
  [ "${#MERGE_DIRS[@]}" -gt 0 ] || { echo "用法:--rescore <dir1> <dir2> ..."; exit 1; }
  rtmp=$(mktemp -d) || exit 1
  status=0; stage=""
  trap 'rm -rf "$rtmp"; [ -z "$stage" ] || rm -f "$stage"' EXIT
  for d in "${MERGE_DIRS[@]}"; do
    f="$rtmp/original.json"
    cp "$d/score.json" "$f" || { status=1; continue; }
    if ! jq -es 'length==1 and (.[0] |
        (.role=="relay" or .role=="exit" or .role=="both") and
        (.facts==null or ((.facts|type)=="object" and (.facts.speed|type)=="array")))' "$f" >/dev/null; then
      echo "跳过 $d(score.json 不完整或角色无效)" >&2; status=1; continue
    fi
    if jq -e '.facts' "$f" >/dev/null 2>&1; then jq '.facts' "$f" > "$rtmp/facts.json"; legacy=0
    else
      legacy=1
      jq '{routes:[.carriers // {} | to_entries[] | select(.value.line != null) | {prov:"?",c:.key,name:"?",score:.value.line}],
           auth:(if (.carriers // {} | length)>0 then (.carriers | with_entries(.value=.value.authenticity)) else {all:.authenticity} end),
           speed:[.speed[]? | . + {status:(if .up==null then "missing" else "ok" end)}],
           speed_expected:3, intl:[], intl_fixed:.intl,
           unlock:{ran:((.unlock_detail // {}) | length > 0), lmc_ok:(.unlock != null), map:(.unlock_detail // {})}, profile:"full"}' "$f" > "$rtmp/facts.json"
    fi
    role=$(jq -r '.role' "$f"); : > "$rtmp/score.md"
    compute_scores "$rtmp/facts.json" "$role" "$rtmp/score.md" 1 || { status=1; continue; }
    out="$d/score.${SCORING_VERSION%%-*}.json"
    stage=$(mktemp "$d/.rescore.XXXXXXXX") || exit 1
    jq --arg source "$(cksum < "$f" | awk '{print $1 ":" $2}')" --arg sv "$SCORING_VERSION" --argjson lg "$legacy" --argjson carriers "$CARRIERS_JSON" --argjson weights "$WEIGHTS_JSON" \
      --argjson total "$(num_or_null "$TOTAL")" --argjson route "$(num_or_null "$ROUTE_SCORE")" --argjson spd "$(num_or_null "$SPEED_SCORE")" \
      --argjson auth "$(num_or_null "$AUTH_SCORE")" --argjson intl "$(num_or_null "$INTL_SCORE")" --argjson unlock "$(num_or_null "$UNLOCK_SCORE")" \
      'del(.args) + {total:$total,route:$route,speed_score:$spd,authenticity:$auth,intl:$intl,unlock:$unlock,weights:$weights,carriers:$carriers,
            rescored:{source_cksum:$source,from:(.version.scoring // "旧"),legacy_facts:($lg==1)}} | .version.scoring=$sv' "$f" > "$stage" && mv -f "$stage" "$out" || exit 1
    stage=""
    old=$(jq -r '"\(.version.scoring // "旧"):总 \(.total // "NA")" + (if .carriers.ct then " 电信 \(.carriers.ct.score // "NA") 联通 \(.carriers.cu.score // "NA") 移动 \(.carriers.cm.score // "NA")" else "" end)' "$f")
    new=$(jq -r '"\(.version.scoring):总 \(.total // "NA")" + (if .carriers.ct then " 电信 \(.carriers.ct.score // "NA") 联通 \(.carriers.cu.score // "NA") 移动 \(.carriers.cm.score // "NA")" else "" end)' "$out")
    echo "$d"; echo "  原评 $old"; echo "  重算 $new → $out"
    [ "$legacy" = 1 ] && echo "  ⚠ 旧记录没有 facts:失败节点在旧记录里是 null,按缺数处理,重算可能偏高;exit/both 的线路分无法拆出,只供参考"
  done
  exit "$status"
fi

if [ "$MODE" = merge ]; then
  command -v jq >/dev/null 2>&1 || { echo "--merge 需要 jq"; exit 1; }
  [ "${#MERGE_DIRS[@]}" -gt 0 ] || { echo "用法:--merge <dir1> <dir2> ..."; exit 1; }
  # 有当前评分版本的重算结果(--rescore 写的 score.<sv>.json)时优先用它
  files=(); for d in "${MERGE_DIRS[@]}"; do
    f="$d/score.json"; side="$d/score.${SCORING_VERSION%%-*}.json"
    [ -s "$f" ] || { echo "缺少 $f" >&2; exit 1; }
    if [ -s "$side" ] && jq -e --arg sv "$SCORING_VERSION" --arg sig "$(cksum < "$f" | awk '{print $1 ":" $2}')" \
        '.version.scoring==$sv and .rescored.source_cksum==$sig' "$side" >/dev/null; then f=$side; fi
    files+=("$f")
  done
  [ "${#files[@]}" -gt 0 ] || exit 1
  if [ "$(jq -rs '[.[].machine_id] | unique | length' "${files[@]}")" -gt 1 ]; then echo "⚠ 这些结果来自不同机器(machine_id 不同),只能并列看,不能当同一台的时段对比" >&2; fi
  if [ "$(jq -rs '[.[] | .facts.speed_provinces // "bj,gd,sh"] | unique | length' "${files[@]}")" -gt 1 ]; then echo "⚠ 测速省份不同,三网平均不可直接比较;按节点表逐节点看" >&2; fi
  if [ "$(jq -rs '[.[].version.scoring] | unique | length' "${files[@]}")" -gt 1 ]; then echo "⚠ 评分版本不同,总分不可直接比较;先 --rescore 再合并" >&2; fi
  jq -rs "$SPEED_JQ"'
    def v: if . == null or . == "" then "/" else tostring end;
    def lbl: "\(.tag // "-")@\((.time_cn // .time // "?")[5:16])";
    def cfg: "\(.config.cc|v)/\(.config.qdisc|v) · wmem \(.config.tcp_wmem_max|v) B · rmem \(.config.tcp_rmem_max|v) B";
    def group_key:
      [.machine_id,.config.cc,.config.qdisc,(.config.tcp_wmem_max | tonumber? // null),.version.measure,(.facts.speed_endpoint // "tq-ipv4-object-storage")]
      + (if (.version.measure // "" | startswith("m5-")) or .config.tcp_rmem_max!=null
         then [(.config.tcp_rmem_max | tonumber? // null)] else [] end);
    def prepare:
      (.facts // . | samples) as $nodes
      | . + {nodes:$nodes, measured:([$nodes[] | select(observed)] | length)}
      | .peak_day = (if (.speed_epoch | type) == "number" then
          ((.speed_epoch + 28800) | gmtime) as $t
          | if $t[3]>=20 and $t[3]<23 then ($t|strftime("%Y-%m-%d")) else null end
        else null end);
    def summary_row:
      [(.tag // "-"), (.time_cn // .time // "?"),
       (if .peak_day then "晚高峰" elif (.speed_epoch|type)=="number" then "非晚高峰" else "无测速时间" end),
       (.machine_id|v), cfg, (.facts.speed_provinces // "bj,gd,sh"), "\(.measured)/\(.nodes|length)",
       (.version.scoring // "旧"), .role, (if .role=="relay" and (.nodes|rank_ready|not) then null else .total end),
       .carriers.ct.score?, .carriers.cu.score?, .carriers.cm.score?, "\(.traffic.rx_mb|v)/\(.traffic.tx_mb|v)"]
      | "| " + (map(v)|join(" | ")) + " |";
    # 一晚内同机、同配置、同节点的重复观测。中位数仅描述成功速率，失败和缺测另列。
    def median:
      sort | length as $n | if $n==0 then null else
        (.[(($n-1)/2|floor)] + .[($n/2|floor)]) / 2 end;
    def repeats:
      group_by(.peak_day)[] | .[0].peak_day as $day
      | group_by(.speed_epoch)
      | map(unique_by(.nodes))
      | (.[] | select(length>1) | "  - \($day) 有记录的测速开始秒相同、节点结果冲突，已从同晚复测统计剔除。"),
        (map(select(length==1) | .[0])
      | select(length>=2) | [.[].nodes[]] | group_by(.node)
      | map(select(length>=2)
          | [ .[] | .up | numbers ] as $ok
          | [ .[] | select(.status=="failed") ] as $failed
          | [.[0].node, ($ok|length), ($failed|length), (length-($ok|length)-($failed|length)),
             ($ok|min), ($ok|median), ($ok|max)])
      | select(length>0)
      | "  - \($day) 同晚 TQ 单线程复测（回程 Mbps）", "",
        "| 节点 | 成功 | 失败 | 缺测 | 最低 | 中位数 | 最高 |",
        "|---|---:|---:|---:|---:|---:|---:|",
        (.[] | "| " + (map(v)|join(" | ")) + " |"), "");
    def peak_summary:
      . as $group
      | "- 机器 \(.[0].machine_id // "未知") · \(.[0]|cfg) · \(.[0].version.measure // "采集版本未知")",
        repeats,
        (.[] | ([.nodes[] | select(observed and has_rt)]|length) as $paired
          | if .measured==0 then "  - \(.peak_day) 无有效回程测速"
            elif any(.nodes[]; hit) then empty
            elif ($paired==9) then "  - \(.time_cn // .peak_day) 本次北上广九个节点回程均 ≥50 Mbps 且重传均 <5%"
            else "  - \(.peak_day) 速度及重传齐全 \($paired)/9 个节点，覆盖不足" end),
        ([$group[] | .peak_day as $day | .nodes[] | select(hit) | {day:$day,node,up,rt,status}]
          | group_by(.node)[] | (map(.day)|unique) as $days
          | "  - \(.[0].node) " + (if ($days|length)>1 then "重复触线(\($days|length) 个晚上)" else "这晚触线" end)
            + "，" + (unique | map("\(.day) 回程 \(if .status=="failed" then "failed" else (.up|v) end) Mbps / 重传 \(.rt|v)%") | join("；")));
    sort_by(.time_epoch // 0) | map(prepare) as $all
    | ("| 时段 | 北京时间 | 窗口 | 机器 | 配置 | 测速省份 | 回程覆盖 | 评分版本 | 口径 | 总分 | 电信 | 联通 | 移动 | 流量收/发 MB |",
       "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"),
      ($all[] | summary_row),
      "",
      ( [$all[] | lbl] as $tags
        | ("| 节点 | " + ($tags | map("\(.) 回程 Mbps | \(.) 重传 %") | join(" | ")) + " |"),
          ("|---|" + ($tags | map("---|---|") | join(""))),
          ( [$all[] | .nodes[] | .node] | unique[] as $n
            | "| \($n) | " + ( [ $all[] | ( [.nodes[] | select(.node==$n)][0] // {} ) | "\(if .status=="failed" then "failed" else (.up|v) end) | \(.rt|v)" ] | join(" | ") ) + " |" ) ),
      "",
      "## 晚高峰结论(北京时间 20:00–23:00 内的测速)",
      ([$all[] | select(.peak_day)] | group_by(group_key)[]
        | if (.[0] | group_key | all(.[]; . != null and . != "")) then peak_summary
          else .[] | [.] | peak_summary end),
      (if all($all[]; .peak_day==null) then "- 没有可验证的晚高峰测速记录" else empty end),
      ([$all[] | select(.speed_epoch == null)] | if length>0 then "- \(length) 条记录缺测速时间，未计入晚高峰" else empty end),
      "- 第 3 级(已定位拥塞点)要同一时刻的逐跳证据,脚本只出前两级"
  ' "${files[@]}" || exit 1
  exit 0
fi

# =============================================================================
#  正式运行
# =============================================================================
[ "$(id -u)" = 0 ] || { echo "请以 root 运行(nping 需要原始套接字)"; exit 1; }
[ -z "$OUT" ] && OUT="./vpseval-$(date +%Y%m%d-%H%M%S)${TAG:+-$TAG}"
mkdir -p "$OUT" || exit 1
RAW="$OUT/raw"; mkdir -p "$RAW" || exit 1
REPORT="$OUT/.report-body.md"; JSON="$OUT/score.json"; RUN_EPOCH=$(date +%s)
TMPD=$(mktemp -d) || exit 1
NIC=$(ip -o route get 1.1.1.1 2>/dev/null | sed -nE 's/.* dev ([^ ]+).*/\1/p')
[ -n "$NIC" ] && [ -r "/sys/class/net/$NIC/statistics/rx_bytes" ] || NIC=""
read -r TR_START_RX TR_START_TX <<<"$(nic_bytes)"; : > "$RAW/traffic.tsv"
# 空闲底噪:下载任何东西之前采 5 秒,结束时按各段用时扣除
BASE_RX_BPS=0; BASE_TX_BPS=0
if [ -n "$NIC" ]; then sleep 5; read -r x1 x2 <<<"$(nic_bytes)"; BASE_RX_BPS=$(( (x1-TR_START_RX)/5 )); BASE_TX_BPS=$(( (x2-TR_START_TX)/5 )); TR_START_RX=$x1; TR_START_TX=$x2; fi

# ---------- 依赖(记录本次安装,结束时卸载) ----------
hdr "0 / 环境准备"
PKG=""
command -v apt-get >/dev/null 2>&1 && PKG="apt"
command -v dnf >/dev/null 2>&1 && PKG="dnf"
command -v yum >/dev/null 2>&1 && [ -z "$PKG" ] && PKG="yum"
INSTALLED_PKGS=(); INSTALLED_FILES=()
pkg_present(){ case "$PKG" in apt) dpkg -s "$1" >/dev/null 2>&1;; dnf|yum) rpm -q "$1" >/dev/null 2>&1;; *) return 1;; esac; }
ensure(){ # $1 命令 $2 包名
  command -v "$1" >/dev/null 2>&1 && return 0
  log "  安装 $2 ..."
  local had=0; pkg_present "$2" && had=1
  case "$PKG" in
    apt) DEBIAN_FRONTEND=noninteractive apt-get -qq update >/dev/null 2>&1; DEBIAN_FRONTEND=noninteractive apt-get -qq install -y --no-install-recommends "$2" >/dev/null 2>&1;;
    dnf|yum) $PKG install -y "$2" >/dev/null 2>&1;;
  esac
  if command -v "$1" >/dev/null 2>&1; then [ "$had" = 0 ] && INSTALLED_PKGS+=("$2"); return 0; fi
  return 1; }
cleanup(){
  rm -rf "$TMPD"
  [ "$KEEP_TOOLS" = 1 ] && return
  local f
  for f in ${INSTALLED_FILES[@]+"${INSTALLED_FILES[@]}"}; do rm -f "$f"; done
  if [ "${#INSTALLED_PKGS[@]}" -gt 0 ]; then
    log "  卸载本次安装的包:${INSTALLED_PKGS[*]}(依赖库保留;--keep-tools 可保留全部)"
    case "$PKG" in
      apt) DEBIAN_FRONTEND=noninteractive apt-get -qq remove -y "${INSTALLED_PKGS[@]}" >/dev/null 2>&1;;
      dnf|yum) $PKG remove -y "${INSTALLED_PKGS[@]}" >/dev/null 2>&1;;
    esac
  fi; }
trap cleanup EXIT
trap 'exit 130' INT TERM

ensure curl curl; ensure jq jq || { echo "jq 安装失败,无法生成 score.json"; exit 1; }
ensure nping nmap || log "  ${C_Y}nping 不可用,藏路由段将标 NA${C_N}"
ensure getent libc-bin >/dev/null 2>&1 || true
if ! command -v nexttrace >/dev/null 2>&1; then
  log "  安装 nexttrace ..."
  fetch_tool https://nxtrace.org/nt "$TMPD/nt.sh" && bash "$TMPD/nt.sh" >/dev/null 2>&1
  p=$(command -v nexttrace || true); [ -n "$p" ] && INSTALLED_FILES+=("$p")
fi
NT=$(command -v nexttrace || true)
[ -z "$NT" ] && ensure traceroute traceroute
# backtrace(oneclickvirt,交叉校验回程线路,已内置 GIA/GT/CTGNet 区分)
BT=""
if [ "$SKIP_BT" = 0 ]; then
  arch=$(uname -m); bta=amd64; [ "$arch" = aarch64 ] && bta=arm64
  log "  下载 backtrace ($bta) ..."
  fetch_tool "https://github.com/oneclickvirt/backtrace/releases/download/output/backtrace-linux-$bta" "$TMPD/backtrace" 2>/dev/null && chmod +x "$TMPD/backtrace" && BT="$TMPD/backtrace"
fi
PUBIP=$(curl -fsSL4 --max-time 8 https://api.ipify.org 2>/dev/null || echo "unknown")
PUBIP_M=$(mask_ip "$PUBIP")
log "  本机公网 IP:$PUBIP   角色:$ROLE   时段:${TAG:--}   回程目标:$PROV"

# ============================================================================
#  SECTION 1 / 系统信息
# ============================================================================
hdr "1 / 系统信息"
CPU_MODEL=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ //'); [ -z "$CPU_MODEL" ] && CPU_MODEL=$(lscpu 2>/dev/null|grep -m1 'Model name'|cut -d: -f2-|sed 's/^ *//')
NPROC=$(nproc 2>/dev/null || echo 1)
MEM=$(awk '/MemTotal/{printf "%.0f MB",$2/1024}' /proc/meminfo)
VIRT=$(systemd-detect-virt 2>/dev/null || echo "?")
RUN_TIME=$(date '+%F %T %Z')
log "  CPU:$CPU_MODEL ×$NPROC   内存:$MEM   虚拟化:$VIRT"
{ echo "# VPS 评测报告 ($PUBIP_M)"; echo; echo "- 时间:$RUN_TIME${TAG:+ · 时段 $TAG}"; echo "- CPU:$CPU_MODEL ×$NPROC / 内存:$MEM / 虚拟化:$VIRT"; echo "- 角色口径:$ROLE"; } > "$REPORT"

# ============================================================================
#  SECTION 2 / 回程三网线路分级
#  做法:nexttrace -T(TCP,贴近真实流量)到三网代表目标,按跨境段判定线路。
# ============================================================================
hdr "2 / 回程三网线路(TCP 模式)"
declare -A CARRIER_SCORE TQ_LAT TQ_RT
ROUTES_JSON='[]'; AUTH_JSON='{}'; SPEED_JSON='[]'; INTL_JSON='[]'; UNLOCK_JSON='{}'; UNLOCK_RAN=false; UNLOCK_LMC_OK=false
SPEED_EPOCH=""; BG_MBPS=""
nt_trace(){ # $1 target  $2 extra-flags ; 输出纯文本路径
  if [ -z "$NT" ]; then
    local method=-I; [ "$2" = "-T" ] && method=-T
    traceroute -4 "$method" -q1 -m30 -A "$1" 2>/dev/null; return
  fi
  "$NT" -4 -n $2 -q 1 -m 30 "$1" 2>/dev/null | strip_ansi
}
declare -A PNAME=( [bj]=北京 [sh]=上海 [gd]=广东 [sc]=四川 [hb]=湖北 [ln]=辽宁 [ha]=河南 )
case "$PROV" in
  all)  PROVS="bj sh gd sc hb ln ha";;
  core) PROVS="bj sh gd sc";;
  *)    PROVS="sh";;
esac
echo "## 回程线路($PROVS)" >> "$REPORT"
for prov in $PROVS; do
  for c in ct cu cm; do
    host="${prov}-${c}-v4.ip.zstaticcdn.com"
    p=$(nt_trace "$host" "-T"); res=$(grade_xb "$c" "$p")
    case "$res" in *未识别*) p=$(nt_trace "$host" "-T"); res=$(grade_xb "$c" "$p");; esac   # 追踪超时重试一次
    printf '%s\n' "$p" > "$RAW/route-${prov}-${c}-tcp.txt"
    gname="跨境 ${res%|*}"; gscore=${res##*|}
    case "$res" in *未识别*)   # 仍无结果:多为追踪超时,不计入均值
      log "  ${PNAME[$prov]}${CNAME[$c]}: ${C_Y}未识别(追踪超时,不计入)${C_N}"
      echo "- ${PNAME[$prov]}${CNAME[$c]}:未识别(追踪超时,不计入均值)" >> "$REPORT"; UNREC="${UNREC:-} ${PNAME[$prov]}${CNAME[$c]}"; continue;; esac
    [ "$prov" = sh ] && CARRIER_SCORE[$c]=$gscore
    ROUTES_JSON=$(jq -c --arg p "$prov" --arg c "$c" --arg n "${res%|*}" --argjson s "$gscore" '. + [{prov:$p,c:$c,name:$n,score:$s}]' <<<"$ROUTES_JSON")
    col=$C_G; [ "$gscore" -lt 70 ] && col=$C_Y; [ "$gscore" -lt 45 ] && col=$C_R
    log "  ${PNAME[$prov]}${CNAME[$c]}: ${col}${gname} (${gscore})${C_N}"
    echo "- ${PNAME[$prov]}${CNAME[$c]}:$gname ($gscore)" >> "$REPORT"
  done
done
# --- 回程交叉校验:nexttrace(完整IP,主判) vs backtrace(参考) ---
if [ -n "$BT" ]; then
  log "  回程交叉校验(backtrace)..."
  "$BT" 2>/dev/null | strip_ansi > "$RAW/backtrace.txt" || true
  bt_pick(){ local t; for t in $1; do grep -q "$t" "$RAW/backtrace.txt" && { echo "$t"; return; }; done; }
  bt_score(){ case "$1" in
      电信CN2GIA) echo 100;; 电信CTGNET) echo 90;; 电信CN2混合) echo 80;; 电信CN2GT) echo 80;; 电信动态混合) echo 70;; 电信163) echo 40;;
      联通9929混合) echo 85;; 联通9929) echo 100;; 联通CUG) echo 90;; 联通动态混合) echo 70;; 联通4837) echo 50;;
      移动CMIN2混合) echo 80;; 移动CMIN2) echo 90;; 移动动态混合) echo 65;; 移动CMI) echo 60;; 移动CMNET) echo 45;; *) echo "";; esac; }
  declare -A BT_PRIO=( [ct]="电信CN2GIA 电信CTGNET 电信CN2混合 电信CN2GT 电信动态混合 电信163" [cu]="联通9929混合 联通9929 联通CUG 联通动态混合 联通4837" [cm]="移动CMIN2混合 移动CMIN2 移动动态混合 移动CMI 移动CMNET" )
  echo "## 回程交叉校验(nexttrace 主判 / backtrace 参考)" >> "$REPORT"
  for c in ct cu cm; do
    tok=$(bt_pick "${BT_PRIO[$c]}"); sc=$(bt_score "$tok"); mine=${CARRIER_SCORE[$c]:-}
    flag=""
    if [ -n "$sc" ] && [ -n "$mine" ] && { [ "$((mine - sc))" -gt 15 ] || [ "$((sc - mine))" -gt 15 ]; }; then
      flag="  ${C_Y}⚠ 分歧→人工看完整路由(raw/route-sh-$c-tcp.txt)${C_N}"
      BT_FLAGS="${BT_FLAGS:-} ${CNAME[$c]}回程 nexttrace/backtrace 分歧;"
    fi
    printf '  %-3s nexttrace=%-3s  backtrace=%s%s\n' "$c" "${mine:-无}" "${tok:-无}" "$flag"
    echo "- $c:nexttrace ${mine:-无} / backtrace ${tok:-无}${flag:+ ⚠分歧}" >> "$REPORT"
  done
fi
log "  去程需在国内本地跑:nexttrace -T -p 22 $PUBIP(电信/联通/移动各一条宽带),结果存 raw/route-fwd-<运营商>.txt"

# ============================================================================
#  SECTION 2b / 教育网(CERNET)回程
# ============================================================================
if [ "$PROFILE" = full ]; then
hdr "2b / 教育网(CERNET)回程"
edu=$(nt_trace "101.6.6.6" "-T"); printf '%s\n' "$edu" > "$RAW/route-edu.txt"
if grep -qE 'AS4538' <<<"$edu"; then EDU="经 CERNET 骨干(AS4538)"
elif grep -qE '101\.6\.|202\.112\.' <<<"$edu"; then EDU="到达 CERNET 节点(未见 AS4538 标注)"
else EDU="未见明显 CERNET 骨干(可能走商业网绕行)"; fi
log "  $EDU"
{ echo; echo "## 教育网回程"; echo "- $EDU(详见 raw/route-edu.txt)"; } >> "$REPORT"

# ============================================================================
#  SECTION 2c / IPv6 三网回程(GIA/GT 靠 59.43 区分,v6 只报线路族)
# ============================================================================
hdr "2c / IPv6 三网回程"
grade_v6(){ local c="$1" p="$2"
  case "$c" in
    ct) if grep -qE 'AS4809' <<<"$p"; then echo "电信 CN2"; elif grep -qE 'AS23764' <<<"$p"; then echo "电信 CTGNet"; elif grep -qE 'AS4134' <<<"$p"; then echo "电信 163"; else echo "电信 ?"; fi;;
    cu) if grep -qE 'AS9929' <<<"$p"; then echo "联通 9929"; elif grep -qE 'AS4837' <<<"$p"; then echo "联通 4837"; else echo "联通 ?"; fi;;
    cm) if grep -qE 'AS58807' <<<"$p"; then echo "移动 CMIN2"; elif grep -qE 'AS58453|AS9808' <<<"$p"; then echo "移动 CMI/普通"; else echo "移动 ?"; fi;;
  esac; }
V6=$(curl -fsSL6 --max-time 6 https://api64.ipify.org 2>/dev/null || true)
if printf '%s' "$V6" | grep -q ':'; then
  log "  本机 IPv6:$V6"
  { echo; echo "## IPv6 回程"; } >> "$REPORT"
  for c in ct cu cm; do
    h6="sh-${c}-v6.ip.zstaticcdn.com"
    if [ -n "$NT" ]; then p6=$("$NT" -6 -n -T -q 1 -m 30 "$h6" 2>/dev/null | strip_ansi); else p6=$(traceroute -6 -T -A -q1 -m30 "$h6" 2>/dev/null); fi
    printf '%s\n' "$p6" > "$RAW/route6-${c}.txt"
    g6=$(grade_v6 "$c" "$p6")
    log "  ${CNAME[$c]} v6:$g6"
    echo "- ${CNAME[$c]} v6:$g6" >> "$REPORT"
  done
else
  log "  无公网 IPv6,跳过"
  { echo; echo "## IPv6 回程"; echo "- 无公网 IPv6"; } >> "$REPORT"
fi
fi   # PROFILE=full:教育网 + IPv6

# ============================================================================
#  SECTION 3 / 藏路由检测(分运营商:TCP 大小包 + ICMP↔TCP 路径)
#  锚点默认用各运营商自己的上海 zstaticcdn 节点;带负载 SYN 用 600B/1200B 两档,
#  1200B 被防火墙丢弃时退回 600B,两档都被丢则该网标 NA(不扣分)。
# ============================================================================
hdr "3 / 藏路由检测(分运营商)"
declare -A AUTH AUTH_NOTE_C SYN_RTT
tcp_rtt(){ # $1 host $2 port $3 datalen → "avg loss"
  local o avg loss
  o=$(nping --tcp -p "$2" --flags syn -c 30 --delay 200ms --data-length "$3" "$1" 2>/dev/null)
  avg=$(sed -nE 's/.*Avg rtt:[[:space:]]*([0-9.]+).*/\1/p' <<<"$o" | head -1)
  loss=$(sed -nE 's/.*Lost:[[:space:]]*[0-9]+[[:space:]]*\(([0-9.]+)%\).*/\1/p' <<<"$o" | head -1)
  case "$avg" in ''|N/A) avg=0;; esac
  echo "${avg:-0} ${loss:-100}"
}
# 精品线 ASN:跨境段由它承载才算精品。ICMP 路径有、TCP 路径没有 → ICMP 优化
declare -A PREMIUM=( [ct]='AS4809|59\.43\.' [cu]='AS9929' [cm]='AS58807' )
{ echo; echo "## 藏路由检测"; echo "| 运营商 | 锚点 | 小包 ms/丢% | 600B | 1200B | 判定 |"; echo "|---|---|---|---|---|---|"; } >> "$REPORT"
for c in ct cu cm; do
  a="${ANCHOR[$c]:-sh-${c}-v4.ip.zstaticcdn.com}"
  if ! command -v nping >/dev/null 2>&1; then AUTH[$c]=NA; AUTH_NOTE_C[$c]="nping 不可用"; continue; fi
  port=80; read -r sr sl <<<"$(tcp_rtt "$a" 80 0)"
  if [ "$sr" = 0 ]; then port=443; read -r sr sl <<<"$(tcp_rtt "$a" 443 0)"; fi
  read -r mr ml <<<"$(tcp_rtt "$a" "$port" 600)"
  read -r br bl <<<"$(tcp_rtt "$a" "$port" 1200)"
  SYN_RTT[$c]=$sr
  icmp_p=$(nt_trace "sh-${c}-v4.ip.zstaticcdn.com" ""); printf '%s\n' "$icmp_p" > "$RAW/route-sh-${c}-icmp.txt"
  io=0
  # TCP 路径要到达国内骨干才比较(追踪失败或全 * 时不判 ICMP 优化)
  if grep -qE "${PREMIUM[$c]}" <<<"$icmp_p" && grep -qE 'AS(4134|4809|4837|9929|9808|58453|58807|23764)|(^|[[:space:]])(59\.43|202\.97)\.' "$RAW/route-sh-${c}-tcp.txt" 2>/dev/null \
     && ! grep -qE "${PREMIUM[$c]}" "$RAW/route-sh-${c}-tcp.txt"; then io=1; fi
  r=$(auth_eval "$sr" "$sl" "$mr" "$ml" "$br" "$bl" "$io")
  AUTH[$c]=${r%%|*}; AUTH_NOTE_C[$c]=${r#*|}
  AUTH_JSON=$(jq -c --arg c "$c" --argjson v "$(num_or_null "${AUTH[$c]}")" '. + {($c):$v}' <<<"$AUTH_JSON")
  log "  ${CNAME[$c]}(${a}:$port)小包 ${sr}ms/${sl}% · 600B ${mr}/${ml}% · 1200B ${br}/${bl}% → ${AUTH[$c]} ${AUTH_NOTE_C[$c]}"
  anchor_label="上海"; [ -n "${ANCHOR[$c]:-}" ] && anchor_label="自定义"
  echo "| ${CNAME[$c]} | ${anchor_label}:$port | $sr / $sl | $mr / $ml | $br / $bl | ${AUTH[$c]}:${AUTH_NOTE_C[$c]} |" >> "$REPORT"
done

# ============================================================================
#  SECTION 2d / 三网测速(TQ 单线程,北上广三网;Ookla 国内节点已不对境外开放)
#  TQ 需 TERM 与伪终端,否则沙箱内直接退出。
# ============================================================================
if [ "$SKIP_SPEED" = 0 ]; then
  hdr "2d / 三网测速(TQ 单线程)"
  cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null); qd=$(sysctl -n net.core.default_qdisc 2>/dev/null)
  wmax=$(sysctl -n net.ipv4.tcp_wmem 2>/dev/null | awk '{print $3}'); rmax=$(sysctl -n net.ipv4.tcp_rmem 2>/dev/null | awk '{print $3}')
  tune="拥塞控制 $cc · 队列 $qd · tcp_wmem 上限 $(( ${wmax:-0}/1048576 )) MB · tcp_rmem 上限 $(( ${rmax:-0}/1048576 )) MB"
  if [ "${wmax:-0}" -lt 16777216 ] || [ "$cc" != bbr ]; then
    log "  ${C_Y}调优状态:$tune —— 未按大 BDP 调优,单线程测速偏低;评测需写调优前值与调优后值${C_N}"
    tune="$tune(未调优)"
  else log "  调优状态:$tune"; fi
  if [ "$NPROC" -le 2 ] && [ "$qd" = cake ]; then
    log "  ${C_Y}队列为 cake 且 CPU ≤2 核:建议换 fq,cake 会先吃满 CPU${C_N}"
    tune="$tune(cake@${NPROC}核,建议 fq)"
  fi
  { echo; echo "- 调优状态:$tune"; } >> "$REPORT"
  # 测速前 5 秒网卡速率:本机其他进程(代理、下载)在跑时测速偏低,写进报告与 score.json
  if [ -n "$NIC" ]; then
    read -r b1r b1t <<<"$(nic_bytes)"; sleep 5; read -r b2r b2t <<<"$(nic_bytes)"
    BG_MBPS=$(awk -v r=$((b2r-b1r)) -v t=$((b2t-b1t)) 'BEGIN{ m=(r>t?r:t)*8/5/1e6; printf "%.1f", m }')
    if awk -v m="$BG_MBPS" 'BEGIN{exit !(m>5)}'; then
      log "  ${C_Y}测速前本机已有 ${BG_MBPS} Mbps 流量,测速结果偏低;停掉代理等服务后重测${C_N}"
      echo "- 测速前本机已有 ${BG_MBPS} Mbps 流量(>5 Mbps),速度偏低" >> "$REPORT"
    else log "  测速前本机流量 ${BG_MBPS} Mbps"; fi
  fi
  # -v4:只测 IPv4;指定省份:TQ 只测这些省的三网节点,并跳过 Apple CDN 满速测试(单次可达数 GB)
  tqp=""; for x in ${SPEED_PROVS//,/ }; do tqp="$tqp --province $x"; done
  log "  运行 TcpQuality --only-speedtest(省份 $SPEED_PROVS,每网 $SPEED_EXPECTED 个节点)..."
  : > "$RAW/tq-speed.raw" || exit 1
  if fetch_tool https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh "$TMPD/tq.sh"; then
    SPEED_EPOCH=$(date +%s)
    TERM=xterm timeout --foreground 900 script -qfc "bash $TMPD/tq.sh --only-speedtest -v4$tqp $([ "$SHARE" = 1 ] || echo --no-rank-upload)" "$RAW/tq-speed.raw" </dev/null >/dev/null 2>&1 || true
  fi
  sed 's/\x1b\][^\x07]*\x07//g; s/\x1b\]8;;[^\x1b]*\x1b\\//g' "$RAW/tq-speed.raw" 2>/dev/null | strip_ansi | tr '\r' '\n' > "$RAW/tq-speed.txt"
  { echo; echo "## 三网测速(TQ 单线程，对象存储端点)"; echo "| 节点 | 回程速度 Mbps | 去程速度 Mbps | 回程延迟 ms | 去程延迟 ms | 回程重传 % |"; echo "|---|---|---|---|---|---|"; } >> "$REPORT"
  # 行格式:"  北京电信  0.00%  112.2Mbps  47.9Mbps  169ms  173ms";失败节点的字段为 failed 或 -。
  # 取最终报告(末个"报告时间"之后)的 IPv4 段,按“城市+运营商”开头匹配,失败行也收进来
  while read -r node rt up dn lu ld; do
    rt=${rt%\%}; up=${up%Mbps}; dn=${dn%Mbps}; lu=${lu%ms}; ld=${ld%ms}
    cu=$(lvl_speed "$up"); cd_=$(lvl_speed "$dn"); cl=$(lvl_lat_cn "$lu"); cl2=$(lvl_lat_cn "$ld"); cr=$(lvl_loss "$rt")
    log "  $(printf '%-6s' "$node") 回程 $(tcol "$cu")${up}${C_N} · 去程 $(tcol "$cd_")${dn}${C_N} Mbps · 延迟 $(tcol "$cl")${lu}${C_N}/$(tcol "$cl2")${ld}${C_N} ms · 重传 $(tcol "$cr")${rt}${C_N}%"
    echo "| $node | $(mark "$cu" "$up" b) | $(mark "$cd_" "$dn") | $(mark "$cl" "$lu") | $(mark "$cl2" "$ld") | $(mark "$cr" "$rt" b) |" >> "$REPORT"
    # status:ok = 回程有数;failed = TQ 报连接失败(计 0 Mbps);missing = 字段为 - 等(缺数,不计)
    stt=missing; [[ "$up" =~ ^[0-9.]+$ ]] && stt=ok; [ "${up,,}" = failed ] && stt=failed
    dst=missing; [[ "$dn" =~ ^[0-9.]+$ ]] && dst=ok; [ "${dn,,}" = failed ] && dst=failed
    SPEED_JSON=$(jq -c --arg n "$node" --arg st "$stt" --arg dst "$dst" --argjson u "$(num_or_null "$up")" --argjson d "$(num_or_null "$dn")" \
      --argjson lu "$(num_or_null "$lu")" --argjson ld "$(num_or_null "$ld")" --argjson r "$(num_or_null "$rt")" \
      '. + [{node:$n,status:$st,down_status:$dst,up:$u,down:$d,lat_up:$lu,lat_down:$ld,rt:$r}]' <<<"$SPEED_JSON")
    case "$node" in 上海电信) TQ_LAT[ct]=$lu; TQ_RT[ct]=$rt;; 上海联通) TQ_LAT[cu]=$lu; TQ_RT[cu]=$rt;; 上海移动) TQ_LAT[cm]=$lu; TQ_RT[cm]=$rt;; esac
  done < <(awk '/报告时间/{buf="";f=1;next} f{buf=buf $0 "\n"} END{printf "%s",buf}' "$RAW/tq-speed.txt" |
            awk '/IPv6[[:space:]]+回程重传/{exit} /^[[:space:]]*(北京|上海|广东)(电信|联通|移动)[[:space:]]/{print}')
  cov=$(jq -r --arg sp "$SPEED_PROVS" "$SPEED_JQ"'
    {speed:.,speed_provinces:$sp} | samples | group_by(.node[-2:]) |
    map("\(.[0].node[-2:]) \(map(select(observed))|length)/\(length)") | join(" · ")' <<<"$SPEED_JSON")
  log "  测速覆盖:$cov"; echo "- 回程覆盖:$cov(失败记 0 Mbps，缺数及重复行不计)" >> "$REPORT"
  link=$(grep -oE 'https://tcpquality\.ibsgss\.uk/r/[A-Za-z0-9_-]+' "$RAW/tq-speed.txt" | head -1)
  [ "$SPEED_JSON" != "[]" ] || { log "  ${C_Y}TQ 测速无结果,见 raw/tq-speed.txt${C_N}"; echo "- TQ 测速无结果,见 raw/tq-speed.txt" >> "$REPORT"; }
  [ -n "$link" ] && echo "- TQ 报告:$link" >> "$REPORT"
  # TLS 握手差异(观察,不计分):TQ“回程延迟”列 = 测速端 TLS 握手耗时的一半(tq-core.sh 显示层),
  # 与第 3 段 zstaticcdn 锚点的 SYN RTT 不是同一端点,也都不是流内 RTT,只能提示“值得用 --longflow 复核”。
  hs=""
  for c in ct cu cm; do
    l=${TQ_LAT[$c]:-}; s=${SYN_RTT[$c]:-0}; [ -z "$l" ] || [ "$s" = 0 ] && continue
    # 重传 ≥2% 时测速延迟含排队,不判握手后劣化
    [ "$(awk -v r="${TQ_RT[$c]:-0}" 'BEGIN{print (r ~ /^[0-9.]+$/ && r<2)?1:0}')" = 1 ] || continue
    if [ "$(awk -v l="$l" -v s="$s" 'BEGIN{print (l-s>40 && l>s*1.3)?1:0}')" = 1 ]; then
      hs="$hs ${CNAME[$c]}(锚点 SYN ${s}ms / TQ TLS 半程 ${l}ms)"
    fi
  done
  HS_NOTE=$hs
  if [ -n "$hs" ]; then log "  ${C_Y}握手延迟差异(不同端点,观察):$hs —— 用 --longflow 复核${C_N}"; echo "- 握手延迟差异(不同端点,观察,不计分):$hs;要定性需家宽端 ↔ 本机长流复核" >> "$REPORT"; fi
fi

# ============================================================================
#  SECTION 4 / 国际互联(落地机)
#  只对就近边缘的 CDN / 任播目标计分;GitHub、Telegram 是单源站,延迟反映地理距离,只报不计分。
# ============================================================================
if [ "$PROFILE" = full ]; then
hdr "4 / 国际互联质量"
INTL_SITES=(
  "Cloudflare|www.cloudflare.com|1" "Akamai|www.akamai.com|1" "Fastly|www.fastly.com|1" "CloudFront|aws.amazon.com|1"
  "Google|www.google.com|1" "YouTube|www.youtube.com|1" "Netflix|www.netflix.com|1" "ChatGPT|chatgpt.com|1"
  "Claude|claude.ai|1" "Microsoft|www.microsoft.com|1" "GitHub|github.com|0" "Telegram|api.telegram.org|0" )
med3(){ sort -n | awk '{a[NR]=$1} END{if(NR==0)print "NA"; else print a[int((NR+1)/2)]}'; }
{ echo; echo "## 国际互联(真实 CDN / 网站)"; echo "| 目标 | TCP 握手 ms | TLS ms | 首字节 ms | HTTP |"; echo "|---|---|---|---|---|"; } >> "$REPORT"
: > "$RAW/intl-sites.txt"; is_n=0; is_fail=0
for e in "${INTL_SITES[@]}"; do
  IFS='|' read -r name host scored <<<"$e"; tcps=(); tlss=(); ttfbs=(); code=000
  for i in 1 2 3; do
    # -4:双栈不完整的机器上 curl 先试 IPv6,约 200ms 后才回落,握手时间会虚高
    out=$(curl -4 -so /dev/null --max-time 8 -A "Mozilla/5.0" \
      -w '%{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer} %{http_code}' "https://$host/" 2>/dev/null) || true
    read -r dn cn ap st hc <<<"$out"
    echo "$name $host $out" >> "$RAW/intl-sites.txt"
    [ "${hc:-000}" = 000 ] && continue
    code=$hc
    tcps+=("$(awk -v a="$cn" -v b="$dn" 'BEGIN{printf "%.1f",(a-b)*1000}')")
    tlss+=("$(awk -v a="$ap" -v b="$cn" 'BEGIN{printf "%.1f",(a-b)*1000}')")
    ttfbs+=("$(awk -v a="$st" -v b="$dn" 'BEGIN{printf "%.0f",(a-b)*1000}')")
  done
  nok=$(printf '%s\n' "${tcps[@]:-}" | grep -c . || true)
  tcp=$(printf '%s\n' "${tcps[@]:-}" | grep . | med3); tls=$(printf '%s\n' "${tlss[@]:-}" | grep . | med3); ttfb=$(printf '%s\n' "${ttfbs[@]:-}" | grep . | med3)
  li=$(lvl_lat_intl "$tcp")
  INTL_JSON=$(jq -c --arg n "$name" --argjson t "$(num_or_null "$tcp")" --argjson ok "$nok" --argjson sc "$([ "$scored" = 1 ] && echo true || echo false)" \
    '. + [{name:$n,tcp:$t,ok:$ok,scored:$sc}]' <<<"$INTL_JSON")
  if [ "$scored" = 1 ]; then
    # 3 次里至少成功 2 次才计分,否则按失败记 0(计分在 compute_scores)
    [ "$nok" -lt 2 ] && is_fail=$((is_fail+1)); is_n=$((is_n+1)); nm=$name
  else nm="$name(源站)"; fi
  log "  $(printf '%-13s' "$nm") TCP $(tcol "$li")${tcp}${C_N}ms · TLS ${tls}ms · 首字节 ${ttfb}ms · $code"
  echo "| $nm | $(mark "$li" "$tcp")(成功 $nok/3) | $tls | $ttfb | $code |" >> "$REPORT"
done
log "  ${is_n} 个边缘目标计分,失败 ${is_fail}"
echo "- 计分:边缘目标 IPv4 TCP 握手 5ms=100 → 200ms=20,3 次成功不足 2 次记 0;源站与首字节只报" >> "$REPORT"
fi   # PROFILE=full:国际互联

# ============================================================================
#  SECTION 5 / 解锁(lmc999 主判 + 自带 curl 复核 + DNS 解锁识别)
# ============================================================================
if [ "$SKIP_UNLOCK" = 0 ]; then
  hdr "5 / 流媒体 / AI 解锁"
  UNLOCK_RAN=true
  : > "$RAW/unlock.txt" || exit 1
  { fetch_tool https://raw.githubusercontent.com/lmc999/RegionRestrictionCheck/main/check.sh "$TMPD/lmc.sh" || fetch_tool https://check.unlock.media "$TMPD/lmc.sh"; } &&
  bash "$TMPD/lmc.sh" -M 4 -R 0 </dev/null 2>/dev/null | strip_ansi | tr -d '\r' > "$RAW/unlock.txt" || true
  [ -s "$RAW/unlock.txt" ] && UNLOCK_LMC_OK=true
  lmc_val(){ local esc line
    esc=$(printf '%s' "$1" | sed 's/[][+.*^$()|{}?\\]/\\&/g')
    line=$(grep -iE "^[[:space:]]*${esc}[[:space:]]*:" "$RAW/unlock.txt" | head -1)
    printf '%s' "$line" | sed 's/^[^:]*:[[:space:]]*//; s/[[:space:]]*$//'; }
  # 自带复核(第二来源):Netflix 非自制剧/自制剧标题页;Claude 地区拦截跳转;ChatGPT 地区
  own_check(){ local code loc
    case "$1" in
      Netflix) # 与 lmc999 同两部非自制剧,但用独立请求:任一页面无 "Oh no!" = 解锁,都有 = 仅自制剧
        local t1 t2
        t1=$(curl -4 -fsL --max-time 12 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" -H 'accept-language: en-US,en;q=0.9' https://www.netflix.com/title/81280792)
        t2=$(curl -4 -fsL --max-time 12 -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" -H 'accept-language: en-US,en;q=0.9' https://www.netflix.com/title/70143836)
        if [ -z "$t1" ] || [ -z "$t2" ]; then echo unk
        elif grep -q 'Oh no!' <<<"$t1" && grep -q 'Oh no!' <<<"$t2"; then echo part
        else echo yes; fi;;
      Claude)
        loc=$(curl -4 -s -o /dev/null --max-time 10 -A "Mozilla/5.0" -w '%{http_code} %{redirect_url}' https://claude.ai/)
        case "$loc" in *unavailable*) echo no;; 2*|3*) echo yes;; *) echo unk;; esac;;
      ChatGPT)
        loc=$(curl -4 -s --max-time 10 https://chatgpt.com/cdn-cgi/trace | sed -n 's/^loc=//p')
        case "$loc" in CN|HK|RU|IR|KP|SY|CU|MO|"") echo "${loc:+no}";; *) echo yes;; esac;;
      *) echo "";;
    esac; }
  # DNS 解锁识别:系统解析与 1.1.1.1 DoH 结果无交集,且两边首个 IP 的起源 ASN 不同 → 疑似 DNS 解锁
  # (只比 IP 会被 CDN 地理解析误报;DNS 解锁返回的是解锁商代理 IP,ASN 与平台 CDN 不同)
  doh(){ curl -s --max-time 6 -H 'accept: application/dns-json' "https://1.1.1.1/dns-query?name=$1&type=A" | jq -r '.Answer[]? | select(.type==1) | .data' 2>/dev/null | sort -u; }
  sysdns(){ getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u; }
  ip_asn(){ curl -s --max-time 8 "https://stat.ripe.net/data/prefix-overview/data.json?resource=$1" | jq -r '.data.asns[0].asn // empty' 2>/dev/null; }
  dns_flag(){ local a b x y; a=$(sysdns "$1"); b=$(doh "$1"); { [ -z "$a" ] || [ -z "$b" ]; } && return 1
    [ -n "$(comm -12 <(echo "$a") <(echo "$b"))" ] && return 1
    x=$(ip_asn "$(head -1 <<<"$a")"); y=$(ip_asn "$(head -1 <<<"$b")")
    [ -n "$x" ] && [ -n "$y" ] && [ "$x" != "$y" ]; }
  declare -A UL_DOMAIN=( [ChatGPT]=chatgpt.com [Claude]=claude.ai ["Google Gemini"]=gemini.google.com [Netflix]=www.netflix.com ["Disney+"]=www.disneyplus.com ["YouTube Premium"]=www.youtube.com ["Amazon Prime Video"]=www.primevideo.com )
  NS=$(awk '/^nameserver/{print $2}' /etc/resolv.conf 2>/dev/null | while read -r x; do mask_ip "$x"; echo; done | paste -sd, -)
  { echo; echo "## 解锁(加权,AI 权重高)"; echo "| 平台 | lmc999 | 复核 | 计分 |"; echo "|---|---|---|---|"; } >> "$REPORT"
  for k in "${UL_ORDER[@]}"; do
    raw=$(lmc_val "$k"); a=$(unlock_class "$raw"); b=$(own_check "$k")
    st=$a; note=""
    if [ -n "$b" ] && [ "$b" != unk ]; then
      if [ "$a" = unk ]; then
        # 复核只看地区/页面可达,证据弱于主检:主检未知时只接受“未解锁/部分”,不升级成完整解锁
        if [ "$b" = yes ]; then note="lmc999 无结果,复核可达(不计分)"; else st=$b; note="lmc999 无结果,用复核"; fi
      elif [ "$a" != "$b" ]; then
        # 分歧取较低档,并提示人工复核
        pa=$(unlock_pts "$a"); pb=$(unlock_pts "$b")
        st=$(awk -v x="$pa" -v y="$pb" -v a="$a" -v b="$b" 'BEGIN{print (x<=y)?a:b}'); note="⚠ 分歧,取低档"
      fi
    fi
    dns_flag "${UL_DOMAIN[$k]}" && { note="${note:+$note;}疑似 DNS 解锁(nameserver $NS)"; DNS_FLAGS="${DNS_FLAGS:-} $k"; }
    case "$st" in yes) m="✓";; part) m="½";; no) m="✗";; *) m="?";; esac
    log "  $m $k  [lmc999: ${raw:-无}${b:+ · 复核 $b}]${note:+ $note}"
    echo "| $k | ${raw:-无} | ${b:-/} | $st${note:+($note)} |" >> "$REPORT"
    UNLOCK_JSON=$(jq -c --arg k "$k" --arg s "$st" '. + {($k):$s}' <<<"$UNLOCK_JSON")
  done
  [ "$UNLOCK_LMC_OK" = true ] || { log "  ${C_Y}lmc999 无输出,解锁分记 NA${C_N}"; echo "- lmc999 无输出,解锁分记 NA" >> "$REPORT"; }
  echo "- 部分解锁记半分,失败/未知不计入分母;有效平台权重不到一半时解锁分记 NA。原始见 raw/unlock.txt" >> "$REPORT"
fi

# ============================================================================
#  SECTION 6 / IP 质量(xykt)+ NodeQuality 基线 —— 原始存档,风控分需人读
# ============================================================================
[ "$SKIP_IPQ" = 0 ] || [ "$SKIP_NQ" = 0 ] && hdr "6 / IP 质量 / 基线"
if [ "$SKIP_IPQ" = 0 ]; then
  : > "$RAW/ipquality.txt" || exit 1
  fetch_tool https://IP.Check.Place "$TMPD/ipq.sh" &&
  bash "$TMPD/ipq.sh" -4 -E -y -p 2>/dev/null | strip_ansi > "$RAW/ipquality.txt" || true
  if [ -s "$RAW/ipquality.txt" ]; then log "  IP 质量原始 → raw/ipquality.txt(风控分请人工读)"
  else log "  ${C_Y}IP 质量脚本无输出,需手动跑${C_N}"; fi
fi
if [ "$SKIP_NQ" = 0 ] && [ "$SHARE" = 0 ]; then
  log "  NodeQuality 会把完整公网 IP 与结果上传生成分享页,默认跳过;需要时加 --share"
elif [ "$SKIP_NQ" = 0 ]; then
  # nq 启动后用 read 依次问 4 题(硬件 / IP 质量 / NetQuality / 回程路由),提示进了文件,不喂答案会一直卡住。
  # IP 质量第 6 段已单独跑,答 n;NetQuality 默认低流量模式 l(--nq-full 改为完整测速)。
  nqa="y\nn\n$([ "$NQ_FULL" = 1 ] && echo y || echo l)\ny\n"
  log "  运行 NodeQuality 基线(沙箱,NetQuality $([ "$NQ_FULL" = 1 ] && echo 完整 || echo 低流量)模式)..."
  : > "$RAW/nodequality.txt" || exit 1
  fetch_tool https://run.NodeQuality.com "$TMPD/nq.sh" && printf "$nqa" | bash "$TMPD/nq.sh" 2>/dev/null | strip_ansi > "$RAW/nodequality.txt" || true
  if [ -s "$RAW/nodequality.txt" ]; then log "  nq 原始 → raw/nodequality.txt"; else log "  NodeQuality 无输出"; fi
fi

# ============================================================================
#  SECTION 6b / BGP 上游 + /24 同段邻居黑名单
#  上游来自 RIPEstat asn-neighbours(left = 路径上靠近 Tier1 的一侧,近似上游);以 bgp.tools 人工复核为准。
# ============================================================================
BGP_JSON='{}'
if [ "$SKIP_NB" = 0 ] && [ "$PUBIP" != unknown ]; then
  hdr "6b / BGP 上游 · /24 同段黑名单"
  ni=$(curl -s --max-time 10 "https://stat.ripe.net/data/network-info/data.json?resource=$PUBIP")
  ASN=$(jq -r '.data.asns[0] // empty' <<<"$ni" 2>/dev/null); PFX=$(jq -r '.data.prefix // empty' <<<"$ni" 2>/dev/null)
  pfx_masked=false
  # 更具体的前缀会暴露 IPv4 主机位，公开件只保留 /24。
  if [[ "$PFX" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+/(2[5-9]|3[0-2])$ ]]; then
    PFX="${BASH_REMATCH[1]}.0/24"; pfx_masked=true
  fi
  UPS=""
  if [ -n "$ASN" ]; then
    UPS=$(curl -s --max-time 10 "https://stat.ripe.net/data/asn-neighbours/data.json?resource=AS$ASN" |
      jq -r '[.data.neighbours[]? | select(.type=="left")] | sort_by(-.power) | .[:6] | map("AS\(.asn)") | join(" ")' 2>/dev/null)
  fi
  log "  起源 AS${ASN:-?} · 前缀 ${PFX:-?} · 上游(按可见度)${UPS:-?}"
  { echo; echo "## BGP 与同段"; echo "- 起源 AS${ASN:-?} · 前缀 ${PFX:-?}$([ "$pfx_masked" = true ] && echo "（已打码）")"; echo "- 上游(RIPEstat,按可见度):${UPS:-?};复核:bgp.tools/as/${ASN:-}"; } >> "$REPORT"
  BGP_JSON=$(jq -nc --arg asn "${ASN:-}" --arg pfx "${PFX:-}" --arg ups "${UPS:-}" --argjson masked "$pfx_masked" '{asn:$asn,prefix:$pfx,prefix_masked:$masked,upstreams:($ups|split(" ")|map(select(.!="")))}')
  if command -v getent >/dev/null 2>&1; then
    C24=${PUBIP%.*}
    q(){ local ip="$1" z="$2" rev r; rev=$(awk -F. '{print $4"."$3"."$2"."$1}' <<<"$ip")
      r=$(getent hosts "$rev.$z" 2>/dev/null | awk '{print $1}' | head -1); echo "$ip $z ${r:-none}"; }
    export -f q
    zones=""
    for z in zen.spamhaus.org b.barracudacentral.org bl.spamcop.net; do
      # 测试记录 127.0.0.2 必须命中;返回 127.255.255.x 表示公共解析器被拒
      tr=$(q 127.0.0.2 "$z" | awk '{print $3}')
      case "$tr" in 127.0.0.*) zones="$zones $z";; *) log "  ${C_Y}$z 不可用(测试记录返回 $tr,常见于公共 DNS 被拒)${C_N}";; esac
    done
    if [ -n "$zones" ]; then
      for i in $(seq 1 254); do for z in $zones; do echo "$C24.$i $z"; done; done |
        xargs -P 32 -n 2 bash -c 'q "$0" "$1"' > "$RAW/neighbors-dnsbl.txt" 2>/dev/null
      # 127.0.0.10/11 是 Spamhaus PBL(动态/住宅策略标记),不算滥用
      listed=$(awk '$3 ~ /^127\.0\.0\.[2-9]$/{print $1}' "$RAW/neighbors-dnsbl.txt" | sort -u -t. -k4,4n)
      nl=$(printf '%s\n' "$listed" | grep -c . || true)
      selfhit=$(awk -v ip="$PUBIP" '$1==ip && $3 ~ /^127\.0\.0\.[2-9]$/' "$RAW/neighbors-dnsbl.txt" | grep -c . || true)
      tail=$(printf '%s\n' "$listed" | grep . | sed 's/.*\./ ./' | head -20 | tr -d '\n')
      log "  /24 同段被列入:$nl / 254(查询:$zones)本机:$([ "$selfhit" -gt 0 ] && echo 命中 || echo 干净)${tail:+ · 末段$tail}"
      echo "- /24 同段 DNSBL:$nl / 254 被列入(${zones# });本机 $([ "$selfhit" -gt 0 ] && echo 命中 || echo 干净)${tail:+;末段$tail}" >> "$REPORT"
      BGP_JSON=$(jq -c --argjson n "$nl" --argjson s "$selfhit" '. + {neighbors_listed:$n, self_listed:($s>0)}' <<<"$BGP_JSON")
    else
      echo "- /24 同段 DNSBL:无可用黑名单查询(换非公共 DNS 解析器后重跑)" >> "$REPORT"
    fi
  fi
fi

# ============================================================================
#  评分汇总 —— 先落原始事实 facts,再由 compute_scores 出分(--rescore 走同一函数)
# ============================================================================
hdr "评分(代理适用度)"
FACTS_JSON=$(jq -nc --argjson routes "$ROUTES_JSON" --argjson auth "$AUTH_JSON" --argjson speed "$SPEED_JSON" \
  --argjson e "$SPEED_EXPECTED" --arg sp "$SPEED_PROVS" --argjson intl "$INTL_JSON" \
  --argjson ran "$UNLOCK_RAN" --argjson lok "$UNLOCK_LMC_OK" --argjson map "$UNLOCK_JSON" --arg prof "$PROFILE" \
  '{routes:$routes,auth:$auth,speed:$speed,speed_expected:$e,speed_provinces:$sp,speed_endpoint:"tq-ipv4-object-storage",intl:$intl,
    unlock:{ran:$ran,lmc_ok:$lok,map:$map},profile:$prof}')
printf '%s\n' "$FACTS_JSON" > "$TMPD/facts.json"
compute_scores "$TMPD/facts.json" "$ROLE" "$REPORT" || exit 1

# ---------- 时间、版本与匿名机器 ID ----------
RUN_EPOCH=${RUN_EPOCH:-$(date +%s)}
WIN_EPOCH=${SPEED_EPOCH:-$RUN_EPOCH}
WINDOW=""; [ -z "$SPEED_EPOCH" ] || WINDOW=$(cn_window "$SPEED_EPOCH"); WIN_CN=$(cn_time "$WIN_EPOCH")
case "$TAG" in *peak*) [ -z "$WINDOW" ] || [ "$WINDOW" = peak ] || { log "  ${C_Y}⚠ 标签含 peak,但测速在北京时间 $WIN_CN,晚高峰窗口是 20:00–23:00${C_N}"; PEAK_WARN=1; };; esac
MACHINE_ID=""
if [ -s /etc/machine-id ] && [ "$PUBIP" != unknown ]; then
  MACHINE_ID=$( { cat /etc/machine-id 2>/dev/null; echo "$PUBIP"; } | sha256sum | cut -c1-12)
fi
h256(){ [ -s "$1" ] && sha256sum "$1" | cut -c1-16 || true; }
SELF_SHA=""; [ -f "$0" ] && SELF_SHA=$(h256 "$0")
TOOLS_JSON=$(jq -nc --arg nt "$( [ -n "$NT" ] && "$NT" -V 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -1)" \
  --arg lmc "$(grep -oE '版本: *[0-9.]+' "$RAW/unlock.txt" 2>/dev/null | head -1 | grep -oE '[0-9.]+$')" \
  --arg tq "$(grep -oE 'TcpQuality[^0-9]{0,12}v?[0-9]+\.[0-9]+(\.[0-9]+)?' "$RAW/tq-speed.txt" 2>/dev/null | head -1)" \
  --arg lmcs "$(h256 "$TMPD/lmc.sh")" --arg tqs "$(h256 "$TMPD/tq.sh")" --arg ipqs "$(h256 "$TMPD/ipq.sh")" --arg bts "$( [ -n "$BT" ] && h256 "$BT")" \
  '{nexttrace:$nt,lmc999:$lmc,tcpquality:$tq,sha256_16:({lmc999:$lmcs,tcpquality_entry:$tqs,ipquality:$ipqs,backtrace:$bts}|with_entries(select(.value!="")))}
   | with_entries(select(.value!="" and .value!={}))')
CONFIG_JSON=$(jq -nc --arg cc "${cc:-}" --arg qd "${qd:-}" \
  --arg wm "${wmax:-}" --arg rm "${rmax:-}" '{cc:$cc,qdisc:$qd,tcp_wmem_max:$wm,tcp_rmem_max:$rm}')

# ---------- 流量(结束计数后再写 score.json,流量随结果一起存档) ----------
traffic_mark ""
TRAFFIC_JSON='null'
if [ -n "$NIC" ]; then
  read -r erx etx <<<"$(nic_bytes)"
  mb(){ awk -v b="$1" 'BEGIN{ if(b<0)b=0; printf "%.0f", b/1048576}'; }
  # 扣除第 0 段之前空闲 5 秒的底噪(按各段用时)
  TRAFFIC_JSON=$(awk -F'\t' -v br="${BASE_RX_BPS:-0}" -v bt="${BASE_TX_BPS:-0}" '
    { r=$2-br*$4; t=$3-bt*$4; if(r<0)r=0; if(t<0)t=0; R+=r; T+=t
      printf "%s{\"section\":\"%s\",\"rx_mb\":%.0f,\"tx_mb\":%.0f,\"secs\":%d}", (NR>1?",":""), $1, r/1048576, t/1048576, $4 }
    END{ printf "\n%.0f %.0f\n", R/1048576, T/1048576 }' "$RAW/traffic.tsv")
  read -r TRX TTX <<<"$(tail -1 <<<"$TRAFFIC_JSON")"
  TRAFFIC_JSON=$(jq -nc --argjson s "[$(head -1 <<<"$TRAFFIC_JSON")]" --argjson rx "$TRX" --argjson tx "$TTX" \
    --argjson bgr "$(awk -v b="${BASE_RX_BPS:-0}" 'BEGIN{printf "%.0f", b}')" --argjson bgt "$(awk -v b="${BASE_TX_BPS:-0}" 'BEGIN{printf "%.0f", b}')" \
    '{rx_mb:$rx,tx_mb:$tx,idle_rx_Bps:$bgr,idle_tx_Bps:$bgt,sections:$s}')
  log "  本次流量($NIC,已扣空闲底噪):收 $TRX MB · 发 $TTX MB"
  { echo; echo "## 流量"; echo "| 段 | 收 MB | 发 MB | 用时 s |"; echo "|---|---|---|---|";
    jq -r '.sections[] | "| \(.section) | \(.rx_mb) | \(.tx_mb) | \(.secs) |"' <<<"$TRAFFIC_JSON"
    echo "| **合计** | **$TRX** | **$TTX** | |"
    echo "- 网卡计数,已按开始前空闲 5 秒的速率扣除底噪(收 $(mb "${BASE_RX_BPS:-0}") MB/s)"; } >> "$REPORT"
fi

# ---------- score.json:原始事实 facts + 由 facts 算出的分(数值统一为数字或 null) ----------
if ! jq -n --arg ip "$PUBIP_M" --arg role "$ROLE" --arg tag "$TAG" --arg time "$RUN_TIME" \
  --argjson ep "$RUN_EPOCH" --argjson sep "$(num_or_null "$SPEED_EPOCH")" --arg wcn "$WIN_CN" --arg win "$WINDOW" \
  --arg mid "$MACHINE_ID" --arg mv "$MEASURE_VERSION" --arg sv "$SCORING_VERSION" --arg self "$SELF_SHA" --arg prov "$PROV" --argjson share "$SHARE" \
  --arg source "$SAMPLE_SOURCE" --argjson skips "[$SKIP_SPEED,$SKIP_UNLOCK,$SKIP_NQ,$SKIP_BT,$SKIP_NB,$SKIP_IPQ]" --argjson nqfull "$NQ_FULL" \
  --argjson tools "$TOOLS_JSON" --argjson config "$CONFIG_JSON" --argjson bg "$(num_or_null "$BG_MBPS")" \
  --argjson carriers "$CARRIERS_JSON" --argjson weights "$WEIGHTS_JSON" --argjson facts "$FACTS_JSON" --argjson traffic "$TRAFFIC_JSON" \
  --argjson unlock_detail "$UNLOCK_JSON" --argjson bgp "$BGP_JSON" \
  --argjson route "$(num_or_null "$ROUTE_SCORE")" --argjson auth "$(num_or_null "$AUTH_SCORE")" --argjson spd "$(num_or_null "$SPEED_SCORE")" \
  --argjson intl "$(num_or_null "$INTL_SCORE")" --argjson unlock "$(num_or_null "$UNLOCK_SCORE")" \
  --argjson total "$(num_or_null "$TOTAL")" \
  '{ip:$ip,machine_id:(if $mid=="" then null else $mid end),version:{measure:$mv,scoring:$sv,script_sha256_16:(if $self=="" then null else $self end),tools:$tools},
    sample_source:$source,options:{provinces:$prov,share:($share==1),nq_full:($nqfull==1),
      skipped_flags:(["speed","unlock","nq","backtrace","neighbors","ipq"] | to_entries | map(select($skips[.key]==1) | .value))},config:($config + {speed_bg_mbps:$bg}),
    role:$role,tag:(if $tag=="" then null else $tag end),time:$time,time_epoch:$ep,speed_epoch:$sep,time_cn:$wcn,window:(if $win=="" then null else $win end),
    total:$total,route:$route,speed_score:$spd,authenticity:$auth,intl:$intl,unlock:$unlock,weights:$weights,
    carriers:$carriers,speed:$facts.speed,unlock_detail:$unlock_detail,bgp:$bgp,traffic:$traffic,facts:$facts}' > "$JSON.tmp"; then
  log "  ${C_R}score.json 生成失败(jq 报错),见上方输出${C_N}"; rm -f "$JSON.tmp"; exit 1
else mv "$JSON.tmp" "$JSON" || exit 1; fi

# ---------- 摘要:放在报告最前,一屏看完结论、缺测与需复核项 ----------
{
  echo; echo "## 摘要"
  echo "- 样机来源：$SOURCE_LABEL"
  echo "- $([ -n "$SPEED_EPOCH" ] && echo 测速时间 || echo 运行时间):北京时间 $WIN_CN($(case "$WINDOW" in peak) echo 晚高峰;; offpeak) echo 非晚高峰;; *) echo 未测速;; esac))${TAG:+ · 标签 $TAG}${PEAK_WARN:+ ⚠ 标签与时段不符} · 评分版本 $SCORING_VERSION"
  [ "$SKIP_SPEED" = 1 ] || echo "- 测速端点：TQ IPv4 对象存储，单线程"
  echo "- 回程线路:$(jq -r '[.routes[]] as $r | ["ct","cu","cm"] | map(. as $c | [$r[] | select(.c==$c)] | select(length>0)
      | ({ct:"电信",cu:"联通",cm:"移动"}[$c]) + " " + (group_by(.name) | map("\(.[0].name)×\(length)") | join("、"))) | join(" · ")' "$TMPD/facts.json")"
  if [ "$ROLE" = relay ]; then
    echo "- 得分:$(for c in ct cu cm; do
        jq -r --arg c "$c" --arg n "${CNAME[$c]}" '.[$c] | "\($n) \(.score // "无测速")" + (if .cap < 100 then "(封顶 \(.cap):最差 \(.worst_up) Mbps / \(.worst_rt)%)" else "" end)' <<<"$CARRIERS_JSON"; done | paste -sd'|' - | sed 's/|/ · /g') · 三网平均 $TOTAL${SCORE_NOTE:+($SCORE_NOTE)}"
  else
    echo "- 综合($ROLE):$TOTAL · 回程线路 $ROUTE_SCORE · 真实性 $AUTH_SCORE · 国际互联 $INTL_SCORE · 解锁 $UNLOCK_SCORE${SCORE_NOTE:+($SCORE_NOTE)}"
  fi
  w=$(jq -r "$SPEED_JQ"' [samples[] | select(observed)] | sort_by(.up // 0) | .[0] // empty | "\(.node) \(.up // "failed") Mbps / 重传 \(.rt // "-")%"' "$TMPD/facts.json")
  [ -n "$w" ] && echo "- 最差测速节点:$w"
  miss=""
  [ -n "${UNREC:-}" ] && miss="$miss 回程未识别 ${UNREC# };"
  [ "$SKIP_SPEED" = 1 ] && miss="$miss 测速跳过;"
  [ "$SKIP_SPEED" = 0 ] && for c in ct cu cm; do
    n=$(( ${S_OK[$c]:-0} + ${S_FAIL[$c]:-0} ))
    [ "$n" -lt "$SPEED_EXPECTED" ] && miss="$miss ${CNAME[$c]}测速 $n/$SPEED_EXPECTED;"
  done
  for c in ct cu cm; do [ "$(jq -r --arg c "$c" '.[$c] // "NA"' <<<"$AUTH_JSON")" = NA ] && miss="$miss ${CNAME[$c]}藏路由 NA;"; done
  [ "$UNLOCK_RAN" = true ] && [ "$UNLOCK_SCORE" = NA ] && miss="$miss 解锁 NA;"
  miss=${miss# }; echo "- 缺测:$([ -n "$miss" ] && echo "${miss%;}" || echo 无)"
  rv="${BT_FLAGS:-}${HS_NOTE:+ 握手差异:$HS_NOTE}${DNS_FLAGS:+ 疑似 DNS 解锁:$DNS_FLAGS}"
  awk -v m="${BG_MBPS:-0}" 'BEGIN{exit !(m>5)}' && rv="$rv 测速前本机流量 ${BG_MBPS} Mbps;"
  rv=${rv# }; [ -n "$rv" ] && echo "- 需复核:${rv%;}"
  [ -n "${TRX:-}" ] && echo "- 流量:收 $TRX MB · 发 $TTX MB$([ "$SKIP_SPEED" = 0 ] && echo "(测速省份 $SPEED_PROVS)")"
  echo
} > "$TMPD/summary.md"
{ awk '/^## /{exit} {print}' "$REPORT"; cat "$TMPD/summary.md"; sed -n '/^## /,$p' "$REPORT"; } > "$OUT/report.md"
rm -f "$REPORT"
log "  报告:$OUT/report.md   评分:$JSON   原始:$RAW/(含完整 IP,公开前打码)"
