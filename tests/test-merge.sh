#!/usr/bin/env bash
# 只测试本地归档入口，不启动采集。
set -eu -o pipefail
script=$(cd "$(dirname "$0")/.." && pwd)/scripts/vps-eval.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
jq -n '{
  tag:"peak", role:"relay", machine_id:"A", version:{measure:"m5-test",scoring:"old"},
  speed_epoch:1795870800, args:"--cn-anchor ct:192.0.2.55",
  config:{cc:"bbr",qdisc:"fq",tcp_wmem_max:"16777216",tcp_rmem_max:"33554432"},
  facts:{speed_provinces:"bj,gd,sh",speed_expected:3,
    speed:[("北京","上海","广东") as $p | ("电信","联通","移动") as $c
      | {node:($p+$c),up:400,down:400,rt:0,status:"ok"}]}}' > base.json
fixture(){ mkdir -p "$1"; jq "($2) | .speed=.facts.speed" base.json > "$1/score.json"; }
merge(){ bash "$script" --merge "$@" > report 2> merge-errors || { cat merge-errors >&2; return 1; }; }
contains(){ grep -Fq -- "$1" report || { cat report >&2; echo "缺少 $1" >&2; exit 1; }; }
absent(){ if grep -Fq -- "$1" report; then cat report >&2; echo "意外出现 $1" >&2; exit 1; fi; }
score(){ jq -e "$2" "$1/score.s5.json" >/dev/null || { echo "重算失败 $1 $2" >&2; exit 1; }; }

fixture full '.'
fixture sparse '.facts.speed |= [.[] | select(.node|startswith("北京"))]'
fixture duplicate '.facts.speed[8]=.facts.speed[0]'
fixture subset '.facts.speed_provinces="sh" | .facts.speed_expected=1'
fixture skip '.speed_epoch=null | .window="peak" | .facts.speed=[]'
fixture empty '.facts.speed=[]'
fixture partial '.facts.speed[0].rt=null | .facts.speed[1].down=null'
fixture failure '.facts.speed[8] += {status:"failed",up:null,rt:null}'
fixture next '.speed_epoch+=86400 | .facts.speed[8].up=49'
bash "$script" --rescore full sparse duplicate subset skip partial failure >/dev/null
score full '.total==100 and (has("args")|not)'
score sparse '.total==null and .carriers.cm.score==100'
score duplicate '.total==null and .carriers.ct.speed_ok==2 and .carriers.cm.speed_ok==2'
score subset '.total==null and .carriers.cu.speed_expected==1'
score skip '.total==null'
score partial '.total==null'
score failure '.total!=null and .carriers.cm.cap==40'
merge full; contains '九个节点回程均'; contains '9/9'; contains 's5-'
merge empty; contains '无有效回程测速'; absent '九个节点回程均'
merge skip; contains '缺测速时间'; absent '九个节点回程均'
merge sparse; contains '3/9'; absent '九个节点回程均'
merge duplicate; contains '7/9'; absent '九个节点回程均'
merge subset; contains '3/3'; absent '九个节点回程均'
merge partial; contains '8/9'; absent '九个节点回程均'
merge failure next; contains '重复触线(2 个晚上)'
merge failure failure; contains '这晚触线'; absent '重复触线'
for change in '.machine_id="B"' '.machine_id=null' '.config.cc="cubic"' \
              '.config.tcp_wmem_max="16777217"' '.config.tcp_rmem_max="1"' \
              '.config.tcp_wmem_max=""' '.config.qdisc=null' '.version.measure="m4-test"'; do
  fixture other ".speed_epoch+=86400 | .facts.speed[8].rt=5 | $change"
  merge failure other; contains '这晚触线'; absent '重复触线'
done
fixture other '.speed_epoch=1795878000 | .window="peak" | .facts.speed[8].rt=5'
merge other; contains '非晚高峰'; absent '这晚触线'
fixture other '.speed_epoch=1795867200 | .facts.speed[8].rt=5'
merge other; contains '这晚触线'
fixture other '.facts.speed[8].rt=4.99 | .facts.speed[8].up=50'
merge other; contains '九个节点回程均'
# 同晚范围只用成功样本。保留明确失败，未选省份不算该节点缺测。
fixture rep1 '.facts.speed[8].up=80'
fixture rep2 '.speed_epoch+=600 | .facts.speed[8].up=240'
fixture rep3 '.speed_epoch+=1200 | .facts.speed[8] += {status:"failed",up:null}'
fixture rep4 '.speed_epoch+=1800 | .facts.speed[8].up=null'
fixture sh '.speed_epoch+=2400 | .facts.speed_provinces="sh"'
merge rep1 rep1 rep2 rep3 rep4 sh
contains '同晚 TQ 单线程复测'
contains '| 广东移动 | 2 | 1 | 1 | 80 | 160 | 240 |'
contains '| 上海移动 | 5 | 0 | 0 | 400 | 400 | 400 |'
merge rep3 rep4; contains '| 广东移动 | 0 | 1 | 1 | / | / | / |'
merge rep1 rep1; absent '同晚 TQ 单线程复测'
merge rep1 next; absent '同晚 TQ 单线程复测'
fixture conflict '.facts.speed[8].up=5000'
merge rep1 rep2 conflict; absent '同晚 TQ 单线程复测'; contains '节点结果冲突'
fixture alt '.speed_epoch+=600 | .config.cc="cubic"'
merge rep1 alt; absent '同晚 TQ 单线程复测'
fixture alt '.speed_epoch+=600 | .facts.speed_endpoint="different-method"'
merge rep1 alt; absent '同晚 TQ 单线程复测'
if bash "$script" --probe-access home --merge rep1 >report 2>&1; then exit 1; fi
contains '用于标记 --longflow'
if bash "$script" --sample-source unexpected --merge rep1 >report 2>&1; then exit 1; fi
contains '--sample-source 只接受'
# 原始记录被换掉后不能误读旧重算文件。
fixture full '.tag="换机后" | .facts.speed=[]'
merge full; contains '换机后'; contains '0/9'; absent 's5-'
cp full/score.s5.json before
echo '{' > full/score.json
if bash "$script" --rescore full > /dev/null 2>&1; then echo '损坏归档重算意外成功'; exit 1; fi
cmp before full/score.s5.json
mkdir legacy
jq 'del(.facts,.version,.speed_epoch) | .speed=[{node:"北京电信",up:null}]' base.json > legacy/score.json
bash "$script" --rescore legacy >/dev/null
score legacy '.rescored.legacy_facts and .total==null'
merge legacy; contains '缺测速时间'
# 长流只回放 ss 文本；屏蔽外网与监听。
mkdir mock-bin
printf '#!/bin/sh\necho 192.0.2.1\n' > mock-bin/curl
cat > mock-bin/iperf3 <<'SH'
#!/bin/sh
sleep 0.3
[ "$FLOW" = error ] && exit 1
cat <<'IPERF'
[  5]   0.00-1.00 sec 0 Bytes 0.00 Mbits/sec
[  5]   1.00-2.00 sec 10 MBytes 80.00 Mbits/sec
[  5]   2.00-3.00 sec 30 MBytes 240.00 Mbits/sec
[  5]   3.00-3.20 sec 1 MBytes 42.00 Mbits/sec
[  5]   0.00-1.00 sec 1 MBytes 10.00 Mbits/sec (omitted)
[  5]   0.00-3.20 sec 41 MBytes 102.50 Mbits/sec sender
IPERF
if [ "$FLOW" = multi ]; then echo '[  7]   0.00-1.00 sec 10 MBytes 80.00 Mbits/sec'; fi
SH
cat > mock-bin/timeout <<'SH'
#!/bin/sh
shift
exec "$@"
SH
cat > mock-bin/ss <<'SH'
#!/bin/sh
[ "$FLOW" = samples ] || [ "$FLOW" = multi ] || exit 0
cat <<'SS'
0 0 192.0.2.1:5201 192.0.2.2:10001
 cubic rtt:21/5 bytes_sent:111 minrtt:11
0 0 192.0.2.1:5201 192.0.2.2:10002
 bbr rtt:38/7 bytes_sent:1870000 retrans:0/4 minrtt:15
SS
SH
chmod +x mock-bin/*
for mode in samples multi empty error; do
  mkdir "$mode-flow"
  if (cd "$mode-flow" && PATH="$tmp/mock-bin:$PATH" FLOW=$mode bash "$script" --longflow 10 --probe-access home > ../report); then
    if [ "$mode" = multi ]; then
      contains '单流吞吐分段不可用'; absent '约一秒的区间'; continue
    fi
    [ "$mode" = samples ] || { echo "长流 $mode 意外成功"; exit 1; }
    contains '对端接入类型：家宽 · 方向：回程'
    contains '最低 0，中位 80，最高 240；约一秒的区间 3/4'
    [ "$(wc -l < "$mode-flow"/longflow-*/intervals.tsv)" -eq 5 ]
    contains 'minrtt 15 ms'; contains '流内 RTT 中位 38 ms'; contains '重传 0/4'
  else
    case "$mode" in empty) contains '未采到数据连接'; contains '约一秒的区间 3/4';; error) contains 'iperf3 未完成';; *) cat report; exit 1;; esac
  fi
done
echo '归档重算、晚高峰合并及长流回归通过'
