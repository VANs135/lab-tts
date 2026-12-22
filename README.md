# LAB · TTS 半自动结算

面向 Tabletop Simulator 的 La Bataille 系列协作开发项目。通规采用《三十年》，首个作品包为《莫斯科瓦》。

玩家选择行动单位、路线与目标，判断 LOS 与胜负。脚本负责查表、掷骰、伤亡和状态维护。反应由有权选择的玩家决定，明确违规会提示原因并允许确认覆盖。

**当前进度**　已有模块骨架、骰点与火力查表、伤亡与士气、完整射击流程与同时射击快照（T07）、影响区机会反应与方阵提醒（T08–T10）、炮兵全套规则 18.1–18.15 与 18.15.5／7.5.6 起火灭火的衔接层（T09 炮兵部分、T21，含计划到射击环节的薄转发与跳弹逐格重算回调）、夜间覆盖、地图样区、单位／绑定映射，以及接入层的反应面板、违规覆盖与读档恢复。18.15.2 榴弹炮分队是可选条文，默认关闭。通规／专规正文与 45 张表格的文本数据已入库（`core/an_xxx/rules/`、`titles/moscowa/rules/`、`tables/`）。尚无可直接游玩的 TTS 模组；原始表卡图片、PDF、TTS 存档不入库。项目不附带原版素材与游戏存档。

[设计方案](docs/architecture.md) · [规则分工与 22 项验收用例](docs/rules.md) · [协作指南](CONTRIBUTING.md) · [认领任务](https://github.com/VANs135/lab-tts/issues)

## 选一个模块开始

| 目录 | 工作内容 | 首批用例 |
|---|---|---|
| [通规引擎](core/an_xxx/engine/) | 骰子、事件、状态与查表接口 | T01、T05、T20 |
| [通规规则](core/an_xxx/rules/) 与 [表格](core/an_xxx/tables/) | 射击、伤亡、士气、炮兵、移动、骑兵等独立模块 | T02–T13 |
| [莫斯科瓦](titles/moscowa/) | 专规、单位、格与边、剧本、图包映射 | T14–T16、T19、T22 |
| [桌面接入](tts/) | TTS 操作与 UI、回写、保存和撤销 | T17、T18、T20 |
| [构建](tools/) 与 [测试](tests/) | 合并 Lua、数据验证、自动回归 | T01、T16、T21 |

## 本地验证

从仓库根目录执行，使用 Python 3.10+ 和 Lua 5.2。Linux 上命令名通常为 python3 和 lua5.2。

```sh
python -m unittest discover -s tests -p "test_*.py"
python tools/build.py --title moscowa
lua tests/run.lua
```

生成的 `dist/moscowa/Global.lua` 已包含装配模块、表格／单位／地图／剧本等文本数据入口与真实 TTS 回调包装，可粘贴进自己的 TTS 存档副本测试；不要覆盖自己的 TTS 存档，也不要覆盖非构建生成的文件。已实现的测试覆盖 T01–T06、T08–T10、T13–T21（T07、T11、T12、T22 仍是开发目标），逐项实现位置见 [规则与验收用例](docs/rules.md) 的「已实现用例与规则依据」。

## 规则边界

通规不依赖具体作品或 TTS。专规通过数据和 Lua 接口提供差异。TTS 层接收玩家决定并同步结果。作品包只选择实现，不修改通规。接口见 [模块约定](core/an_xxx/contracts/README.md)。

项目为非官方工具。请使用自己有权使用的本地资料。暂未指定开源许可证。
