# TTS 接入层

桌面交互、面板与保存恢复。对应验收 **T17、T18、T20**（见 [规则与验收用例](../../docs/rules.md)）。

本层是纯 Lua 的会话与面板构造，不直接读 TTS 全局对象；由 `global.lua` 装配进 `Global.lua`，真实回调适配器也只在装配层。通规 (`core/`) 不依赖本层，本层不引用任何作品名或目录。

## 文件

| 文件 | 职责 |
|---|---|
| `session.lua` | 动作会话：行动编号／作答方／待恢复步骤、choice／missing／done 结果、重复点击与读档幂等、违规覆盖、不约束门槛 |
| `panel.lua` | 把 `session` 的结果渲染为 TTS XML 面板；分发模拟回调（option／supply／ack） |
| `global.lua` | 装配根：`LAB.session`、`LAB.panel`、`LAB.opportunity`（通规 10／15.6／18.8／18.14／19.7 的纯函数，源码在 `core/an_xxx/rules/opportunity.lua`）以及原有的 `LAB.shiftRoll`、`LAB.nightCavalry` |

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
| `session.result(action)` | 行动记录 | `{kind, actionId, side, step, ...}`；`missing` 带缺项表，`choice` 带选项，`done` 带决定／骰点／弹药 |
| `session.supply(action, key, value)` | 缺项键与玩家补录值 | 只接受清单内的项，补完后转为 `choice` |
| `session.choose(action, id, side)` | 选项、作答方 | 决定一次；重复点击 `duplicate`，改选 `already decided`，非作答方被拒 |
| `session.roll` / `session.spendAmmo` | 有序双骰 1–6／弹药数 | 已掷复用、已扣锁定 |
| `session.loseMarker` / `session.repairMarker` | 标记 id（修复另带 GUID） | `recompute = false`，决定／骰点／弹药原样 |
| `session.save` / `session.load` / `session.sameDecision` | 行动记录或存档表 | 存读后回到同一决定，编号／作答方／步骤都在 |
| `session.violation(spec)` | `id`、`side`、`step`、`kind`（`over_mp`／`over_stack`）、`limit`、`requested`、`rule`，`over_mp` 另需 `unit`、`cost`，`over_stack` 另需 `hex`、`entering` | 越界记录；差额 `requested − limit`，不改局面 |
| `session.violationResult(v)` | 越界记录 | 待答时 `choice`（改动／取消／确认覆盖），答后 `done` |
| `session.answerViolation(v, choice, side, opts)` | `revise`／`cancel`／`override`、作答方、`override` 必带 `reason` | 记下作答；无原因或非作答方被拒 |
| `session.applyViolation(v, state, onContinue)` | 越界记录、局面、可选续算回调 | 取消与改动不改局面且 `continue = false`；覆盖保留原始花费、记录差额／规则／原因，`continue = true` 并调用 `onContinue(record)`；重复落实不重复扣 |
| `session.gates()` | — | `{action_right=false, los=false, victory=false}` |
| `session.selectActor(state, unitId)` | 局面、单位 | 玩家可随时换行动单位，`locked = false` |
| `session.declareLos(state, {from, to, visible})` | 玩家判定的视线 | 只记录，`decided_by = "player"`、`computed = false` |
| `session.advanceTurn(state)` | 局面 | 到剧本末回合只标记 `at_last_turn`，`ended = false`、`auto_victory = false` |
| `session.finishScenario(state, {winner})` | 局面、玩家给出的胜方（可空） | 只记录玩家决定，`auto_victory = false` |
| `panel.render(result)` | `session` 的任一结果 | `{xml, buttons, callback, actionId}` |
| `panel.dispatch(action, event, session)` | 行动／越界记录、模拟回调 `{name, value, side, answer?, reason?}` | 交给 `session` 相应接口并附上最新 `result` |

## 验收对照

- **T17** 剩 2 MP 走 3 MP（规则 13.1.1）、堆叠上限 6 将有 7（规则 11.1.4）：面板显示差额与规则；取消、改动不改局面；确认覆盖必须带原因，局面按原始花费／实际单位落实，日志记下差额、规则、原因且只作用于本次冲突，后续反应与结算继续。
- **T18** 玩家自行更换行动单位、判定视线、推进到剧本末回合：不设行动权锁、不出现 LOS 对话框、不自动判定胜负。
- **T20** 模拟 `choice`、`missing`、`done` 三类结果驱动 XML 面板与回调：保存再加载回到同一决定与待恢复步骤；重复点击、重掷、重扣弹只生效一次；标记丢失后修复不重算。

测试见 `tests/tts/reactions.lua` 与 `tests/test_tts.py`。本地验证：

```sh
python -m unittest discover -s tests -p "test_*.py"
python tools/build.py --title moscowa
lua tests/run.lua
```