# vps-review

面向代理用途的 VPS 测评流程：一键脚本、完整判读手册和测评写作规范。读者是中国 MJJ，机器按两种角色评——线路机/中转看回程三网质量和藏路由，落地机/出口看解锁、IP 纯净度和国际互联。

## 内容

| 路径 | 用途 |
|---|---|
| [scripts/vps-eval.sh](scripts/vps-eval.sh) | 在被测 VPS 上 root 运行的一键评测，输出 `report.md`、`score.json`、`raw/` |
| [references/workflow.md](references/workflow.md) | 完整流程：商家尽调、去程/回程、藏路由、BGP、解锁、多时段合并、常见坑 |
| [references/writing-style.md](references/writing-style.md) | 测评正文的写法与评分口径 |
| [SKILL.md](SKILL.md) | Claude Code / Codex 技能入口，放进 `~/.claude/skills/vps-review/` 即可用 |
| [tests/test-merge.sh](tests/test-merge.sh) | `--merge` / `--rescore` 回归测试 |

## 快速开始

需要 bash ≥ 4（Debian/Ubuntu/RHEL 系自带）。脚本会临时安装 nexttrace、backtrace、nping、jq，测完卸载。

```bash
curl -fsSLO https://raw.githubusercontent.com/err0r4eve3/vps-review/main/scripts/vps-eval.sh
bash vps-eval.sh --role relay --tag pre
```

常用选项：

- `--role relay|exit|both`：评分口径，默认 `both`
- `--tag pre|tuned|peak`：时段标签；晚高峰按北京时间 20:00–23:00 判定
- `--profile speed --speed-provinces sh`：只测回程、藏路由、测速，省流量
- `--merge <dir>...`：合并多次结果，出对比表与晚高峰结论
- `--rescore <dir>...`：按当前评分版本重算旧结果
- `--share`：允许 TQ 分享链接和 NodeQuality 上传（会发出完整 IP，默认关闭）
- `--selftest`：跑内置夹具

完整选项见脚本头部注释。

## 评分

0–100 分，全部来自脚本直接测得的确定性指标，`score.json` 保存原始事实，评分规则更新后可重算。线路机按电信/联通/移动分别打分：晚高峰回程速度 50%、线路等级 30%、回程重传 10%、去程速度 10%，并设最差节点红线。落地机与均衡口径见 [SKILL.md](SKILL.md)。

## 隐私

`report.md` 与 `score.json` 里的 IP 只到 C 段。`raw/` 保留完整原始输出，公开前自行打码。

## 测试

```bash
bash scripts/vps-eval.sh --selftest
bash tests/test-merge.sh
```

两项都需要 bash ≥ 4 和 jq；macOS 自带 bash 3.2 只能跑 `bash -n`。

## 许可证

[MIT](LICENSE)
