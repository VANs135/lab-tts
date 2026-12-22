# TTS 接入层

桌面交互、面板与保存恢复。对应验收 **T17、T18、T19、T20、T21**（见 [规则与验收用例](../../docs/rules.md)）。

本层是纯 Lua 的会话、坐标与面板构造，不直接读 TTS 全局对象；由 `global.lua` 装配进 `Global.lua`。真实 TTS 回调只在 `adapter.lua` 内经注入的 `runtime` 访问物件与广播，其他模块不引用任何作品名或目录。通规 (`core/`) 不依赖本层。

## 文件

| 文件 | 职责 |
|---|---|
| `session.lua` | 动作会话：行动编号／作答方／待恢复步骤、choice／missing／done 结果、重复点击与读档幂等、违规覆盖、不约束门槛 |
| `panel.lua` | 把 `session` 的结果渲染为 TTS XML 面板；分发模拟回调（option／supply／ack） |
| `coords.lua` | 至少三个不共线锚点的图板仿射变换；TTS 世界坐标 → 图板局部（图面像素）→ 格号；路线与跨缝邻格 |
| `adapter.lua` | 真实 TTS 事件适配：选子、落子、逐格移动状态机、GUID↔实例绑定／重绑、公开日志、onSave／onLoad |
| `global.lua` | 装配根与数据入口：`LAB.session`、`LAB.panel`、`LAB.opportunity`（通规 10／15.6／18.8／18.14／19.7 的纯函数，源码在 `core/an_xxx/rules/opportunity.lua`）、`LAB.coords`、`LAB.adapter`、`LAB.roster`、`LAB.pending`、`LAB.installAdapter`、`LAB.onGlobalEvent`、`LAB.shiftRoll`、`LAB.nightCavalry`，以及注入包的数据和标题模块入口 |

## 真实 TTS 事件

- `titles/<作品>/bindings/tts.lua` 只放格网常量（`ox/oy/col/row/radius/half`、图幅范围）与可选锚点；真实图板锚点由 private/ 校准数据在开局 `calibrate()` 或 `installAdapter({ anchors = ... })` 注入。
- `LAB.installAdapter({ roster = LAB.roster, state = LAB.roster.new(units), runtime = ... })` 创建唯一适配器实例；`runtime` 可注入 `getObject / place / broadcast / encode / decode`，默认走 TTS 的 `getObjectFromGUID`／`broadcastToAll`／物件 `setPosition`。
- 生成包顶层 `onLoad / onSave / onObjectPickedUp / onObjectDropped / onClick` 统一转发到 `LAB.onGlobalEvent(name, ...)`；若包内已有同名 Global 回调，顶层包装函数保留并继续调用。`onLoad` 在适配器安装前到达时先挂起存档串，`installAdapter` 后补恢复。
- 事件语义：
  - 拾起／点击（`onPickUp`／`onClick`）：只更新当前选中单位／堆叠，不创建行动、不宣告、不触发反应。
  - 落子（`onDrop`）：先世界→图板局部→格号；格边不明确或跨格远投返回 `preview`（路线／候选格），确认后才落格。
  - 没有已宣告行动时按自由摆放处理：只同步位置索引，不触发机会射击、不进战斗、不调规则步进回调。
  - 已宣告移动（`declareMove`）时，邻格落子逐步进入状态机；反应可把状态置为 `interrupted` 并保存 `pending`（含已定决定与已掷骰），`resumeMove` 继续。进入普通影响区本身不触发机会射击。
  - 绑定／重绑：`bind(guid, instanceId)`、`rebind(guid, instanceId, { confirm = true })`；已有绑定冲突时先返回 `requiresConfirmation`，确认后保留兵力与损失。
  - `onSave` 序列化位置、选中、进行中的行动／等待中的反应与骰点、roster 绑定、公开日志；`onLoad` 恢复动态记录，只报告桌面物件缺失等绑定异常用于校正，不写任何存档、不覆盖用户存档。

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
| `coords.affine(anchors, grid)` | 至少三个不共线锚点 `{hex, world={x,z}}` 或 `{image, world}` | 图面→世界仿射变换；共线返回 `{ok=false}` |
| `coords.worldToHex(point, transform, grid)` | 世界坐标、变换、格网常量 | 格号、图板局部像素、`ambiguous` 候选；图外返回失败 |
| `coords.route(from, to, grid)` | 起止格号 | 连续邻格序列；跨缝共用同一格网 |
| `adapter.new(opts)` | `coords`、`grid`/`anchors`、`roster`、`state`、`runtime`、可选 `onMoveStep` | 适配器实例 |
| `adapter:onPickUp / onClick` | 玩家、TTS 物件（或 GUID）、可选世界坐标 | 选中堆叠；`declared=false`，不改位置、不宣告 |
| `adapter:onDrop` | 玩家、TTS 物件、可选世界坐标 | 自由摆放 `kind=free`；已宣告移动 `kind=move` 或 `kind=preview` |
| `adapter:declareMove(player, spec)` | `id`、`guid`/`guids`、可选 `to`、`path`、`side` | 宣告移动并进入状态机 |
| `adapter:confirmDrop / confirmRoute` | 可选 `{hex=候选格}` | 确认预览路线或格边候选，逐格执行并可被反应中断 |
| `adapter:bind / rebind` | `guid`、`instanceId`、重绑选项 `{confirm=true}` | 绑定结果；歧义重绑先要求确认，确认后保留兵力／损失 |
| `adapter:onSave / onLoad` | —／存档字符串 | 序列化／恢复动态记录；不写存档 |
| `LAB.installAdapter(opts)`／`LAB.onGlobalEvent(name, ...)` | roster 状态与 runtime；TTS 回调名 | 真实 Global 事件统一入口 |
| `LAB.meta` / `LAB.displayName` / `LAB.dataPath` | — | 构建包的作品元信息、显示名与默认数据路径前缀 |
| `LAB.table(id)` / `LAB.tables` | 表 ID 或 `tables/db/<id>.json` 的文件名主干 | 已解析的表格 JSON（不含本地来源路径） |
| `LAB.text(path)` / `LAB.json(path)` | 包内路径，或相对 `LAB.dataPath` 的路径 | 原始文本／解析后的 JSON 文档 |
| `LAB.csv(path)` | 同上 | `{headers, rows, count}`；行是以表头为键的记录 |
| `LAB.onEvent(name, fn)` / `LAB.onGlobalEvent(name, ...)` | 事件名与处理函数 | 装配层分发入口；生成包顶层回调统一转发到这里并保留旧回调 |

## 打包数据与回调

`tools/build.py` 按作品 `manifest.json` 把选定文本／表数据嵌入 `Global.lua`：`LAB.files` 保留文本、`LAB.documents` 保留解析后的 JSON、`LAB.index` 列出条目；数据可配置在 manifest，图片、PDF、原始存档会在构建时被拒绝。生成的顶层 `onLoad / onSave / onObjectPickedUp / onObjectDropped / onClick` 包装统一经过 `LAB.onGlobalEvent`，并兼容 `onObjectPickUp / onObjectDrop` 拼写；若包内原有同名回调存在，会继续调用。

## 验收对照

- **T17** 剩 2 MP 走 3 MP（规则 13.1.1）、堆叠上限 6 将有 7（规则 11.1.4）：面板显示差额与规则；取消、改动不改局面；确认覆盖必须带原因，局面按原始花费／实际单位落实，日志记下差额、规则、原因且只作用于本次冲突，后续反应与结算继续。
- **T18** 玩家自行更换行动单位、判定视线、推进到剧本末回合：不设行动权锁、不出现 LOS 对话框、不自动判定胜负。
- **T20** 模拟 `choice`、`missing`、`done` 三类结果驱动 XML 面板与回调：保存再加载回到同一决定与待恢复步骤；重复点击、重掷、重扣弹只生效一次；标记丢失后修复不重算。

测试见 `tests/tts/reactions.lua`、`tests/tts/adapter.lua`、`tests/tts/global.lua` 与 `tests/test_tts.py`。本地验证：

```sh
python -m unittest discover -s tests -p "test_*.py"
python tools/build.py --title moscowa
lua tests/run.lua
```