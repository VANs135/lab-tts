# TTS 接入层

桌面交互、面板与保存恢复。对应验收 **T17、T18、T20**（见 [规则与验收用例](../../docs/rules.md)）。

本层只负责纯 Lua 会话与面板构造，不实现通用地图/六角格执行器，也不直接读取 TTS 全局对象。由 `global.lua` 装配进 `Global.lua`；通规（`core/`）不依赖本层，本层不引用任何作品名或目录。

## 文件

| 文件 | 职责 |
|---|---|
| `session.lua` | 动作会话：行动编号／作答方／待恢复步骤、choice／missing／done 结果、重复点击与读档幂等、违规覆盖、不约束门槛 |
| `panel.lua` | 把 `session` 的结果渲染为 TTS XML 面板；分发模拟回调（option／supply／ack） |
| `global.lua` | 装配根：会话、面板、机会规则、突击近战与战斗规则模块 |

## 约定

- **行动编号** `id`、**作答方** `side`、**待恢复步骤** `step` 在所有入口强制非空；回调里的行动编号与当前行动不符时按过期回调拒绝。
- 对外业务结果只有三种：`kind = "choice"`（待作答）、`"missing"`（缺数据，列出缺项，不推断）、`"done"`（已成交）。
- 面板回调名固定为 `labPanelClick`；按钮 `value` 编码为 `行动编号|动词:参数`（动词 `option`、`supply`、`ack`）。
- 面板文本与属性值做 XML 转义。
- 同一选择只接受一次：重复点击同项返回 `duplicate`，改选被拒；已掷骰、已扣弹不重复；补标记只修展示，不重算。

## 接口速查

| 接口 | 输入 | 输出 |
|---|---|---|
| `session.newAction(spec)` | `id`、`side`、`step`、`options`（`{id,label}` 或字符串）、可选 `missing`、`markers` | 行动记录 |
| `session.result(action)` | 行动记录 | 结果 `kind/actionId/side/step`；`missing` 带缺项表，`choice` 带选项，`done` 带决定／骰点／弹药 |
| `session.supply(action, key, value)` | 缺项键与玩家补录值 | 只接受清单内的项，补完后转为 `choice` |
| `session.choose(action, id, side)` | 选项、作答方 | 决定一次；重复点击 `duplicate`，改选 `already decided`，非作答方被拒 |
| `session.roll` / `session.spendAmmo` | 有序双骰 1–6／弹药数 | 已掷复用、已扣锁定 |
| `session.loseMarker` / `session.repairMarker` | 标记 id（修复另带 GUID） | `recompute = false`，决定／骰点／弹药原样 |
| `session.save` / `session.load` / `session.sameDecision` | 行动记录或存档表 | 存读后回到同一决定，编号／作答方／步骤都在 |
| `session.violation(spec)` | `id`、`side`、`step`、`kind`（`over_mp`／`over_stack`）、`limit`、`requested`、`rule` | 越界记录；差额 `requested − limit`，不改局面 |
| `session.violationResult(v)` | 越界记录 | 待答时 `choice`（改动／取消／确认覆盖），答后 `done` |
| `session.answerViolation(v, choice, side, opts)` | `revise`／`cancel`／`override`、作答方、覆盖必带原因 | 记下作答；无原因或非作答方被拒 |
| `session.applyViolation(v, state, onContinue)` | 越界记录、局面、可选续算回调 | 取消与改动不改局面；覆盖保留原始花费并记录差额／规则／原因，重复落实不重复扣 |
| `session.gates()` | — | 不自动处理行动权、视线与胜负 |
| `session.selectActor(state, unitId)` | 局面、单位 | 玩家可随时换行动单位 |
| `session.declareLos(state, {from, to, visible})` | 玩家判定的视线 | 只记录玩家决定，不自动计算 |
| `session.advanceTurn(state)` | 局面 | 到剧本末回合只标记状态，不自动结束 |
| `session.finishScenario(state, {winner})` | 局面、玩家给出的胜方 | 只记录玩家决定 |
| `panel.render(result)` | `session` 的任一结果 | XML 面板及按钮 |
| `panel.dispatch(action, event, session)` | 行动／越界记录、模拟回调 | 分发至相应会话接口并附最新结果 |

## 验收对照

- **T17** 超出移动力或堆叠上限：显示差额与规则；取消、改动不改局面；确认覆盖须有原因，且只作用于本次冲突。
- **T18** 玩家自行更换行动单位、判定视线、推进到剧本末回合：不设行动权锁、不自动判定胜负。
- **T20** `choice`、`missing`、`done` 驱动 XML 面板与回调；保存再加载回到同一决定与待恢复步骤；重复点击、重掷、重扣弹只生效一次。

测试见 `tests/tts/reactions.lua` 与 `tests/test_tts.py`。本地验证：

```sh
python -m unittest discover -s tests -p "test_*.py"
python tools/build.py --title moscowa
lua tests/run.lua
```
