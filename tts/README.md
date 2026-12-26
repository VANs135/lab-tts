# TTS 接入层

桌面交互、面板与保存恢复。对应验收 **T17、T18、T19、T20、T21**（见 [规则与验收用例](../../docs/rules.md)）。

本层是纯 Lua 的会话、坐标与面板构造，不直接读 TTS 全局对象；由 `global.lua` 装配进 `Global.lua`。真实 TTS 回调只在 `adapter.lua` 与 `assembly.lua` 内经注入的 `runtime` 访问物件、界面与广播，其他模块不引用任何作品名或目录。通规 (`core/`) 不依赖本层。

## 文件

| 文件 | 职责 |
|---|---|
| `session.lua` | 动作会话：行动编号／作答方／待恢复步骤、choice／missing／done 结果、重复点击与读档幂等、违规覆盖、不约束门槛 |
| `panel.lua` | 把 `session` 的结果渲染为 TTS XML 面板；分发模拟回调（option／supply／ack） |
| `chit_flow.lua` | 抽取杯（5.3.11／8.9）：当前抽到哪张签／哪方先动、这张签期间放行哪些动作 |
| `vp_ledger.lua` | 胜利点数台账（专规 7.0–7.2）：7.1 七栏权重折算、敌方损失加权 ÷10 ＋ 控制地点、净差（法军 − 俄军）；损失分「自动（按盘面 base−strength 重算，只认三栏基本兵种，7.1.1–7.1.4 点名部队只登记待手录）」与「手录」两段，重算只覆盖自动段；只算不判胜负 |
| `morale_panel.lua` | 军士气等级（通规 20.3）：按 OOB 派生的编队归属（单位 `corps`／`beq`）把盘面上被消灭与 PGD 的步兵营等值按军数出来，交 `core` 的 `morale_level.calculate` 查图包士气轨得等级与修正（20.3.2 老近卫加算）；轨表没有的编队（含完全无归属的临时编成）汇总成 `unmatched` 交面板报数，不静默吞掉；手调表键为 `"阵营:编队"`、已损与 PGD 分格，随存档走；查表有缺项就显式报缺 |
| `coords.lua` | 至少三个不共线锚点的图板仿射变换；TTS 世界坐标 → 图板局部（图面像素）→ 格号；路线与跨缝邻格 |
| `adapter.lua` | 真实 TTS 事件适配：选子、落子、逐格移动状态机、GUID↔实例绑定／重绑、公开日志、onSave／onLoad |
| `assembly.lua` | 真实面板装配（Issue #30）：`UI.setXml/UI.show`、作答方分色与发牌者校验、算子兵力/阵型/朝向/翻面/弹药与标记增删回写、写回失败重试、onSave／onLoad、最近一次完整行动撤销 |
| `global.lua` | 装配根与数据入口：`LAB.session`、`LAB.panel`、`LAB.assembly`、`LAB.opportunity`（通规 10／15.6／18.8／18.14／19.7 的纯函数，源码在 `core/an_xxx/rules/opportunity.lua`）、`LAB.coords`、`LAB.adapter`、`LAB.roster`、`LAB.pending`、`LAB.installAdapter`、`LAB.installPanel`、`LAB.onGlobalEvent`、`LAB.shiftRoll`、`LAB.nightCavalry`，以及注入包的数据和标题模块入口 |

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

## 真实面板装配（Issue #30）

- `LAB.installPanel({ runtime = ..., sideColors = { FR = "Blue", RU = "Red" } })`（或 `LAB.createPanelRuntime`）创建 `LAB.panelRuntime`；自动复用 `LAB.adapterInstance`、`rosterState` 与 `session/panel`。生成包顶层新增 `labPanelClick(player_color, value, id)`，面板按钮 XML 的 `onClick` 已固定指向它。
- 默认 `runtime` 走 TTS 全局 `UI.setXml / UI.show / UI.hide / UI.getInputValue / broadcastToAll / getObjectFromGUID` 与物件 `setVar / setTable / flip / setRotation`；`facingAngles` 可覆盖默认的朝向角度表（`N/NE/E/SE/S/SW/W/NW` 与 `front/flank/rear`）。测试可注入同名的纯内存 `runtime`。`runtime.applyUnit / addMarker / removeMarker` 返回 `false` 或 `{ok=false, reason=...}` 即视为回写失败。缺项与越界面板会渲染 `labInput` 输入框；真实三参数按钮回调（`player_color, value, id`）通过 `getInputValue("labInput")` 读取补录值或覆盖原因，事件表直接传入的 `answer`／`reason` 优先。
- 分色作答：`sideColors` 可为 TTS 颜色名（`Blue`/`Red` 等）或 `#RRGGBB`；面板标题与按钮按作答方着色。已配置的 `sideColors` 会从自动调色板中预留，避免另一侧拿到同色。`player_color` 通过 `playerSides` 或 `sideColors` 反查到作答方，映射到另一方时拒绝点击；`strictPlayers = true` 时未映射颜色也拒绝，默认允许单人代双方操作。
- 行动 `spec.effects`（或 `assembly:present(action, { effects = ... })`）描述结算回写；越界面板只在确认覆盖时执行 `effects`，取消／改动不改局面：

  ```lua
  effects = {
      units = {
          { guid = "...", strength = 10, formation = "square",
            facing = "SW", flipped = true, ammoDelta = -1 },
      },
      markers = {
          add = { { id = "pgd", guid = "...", target = "..." } },
          remove = { { id = "old", guid = "...", target = "..." } },
      },
      spendAmmo = 1, -- 可选：按行动弹药锁定扣减算子弹药
      log = "公开日志文本",
  }
  ```

  目标也可用 `instance` 或 `unitId` 引用，由 roster/绑定解析为 GUID；`ammo` 表示写入后的绝对值，`ammoDelta`／`ammoSpent` 表示增减，`spendAmmo` 或已通过 `session.spendAmmo` 锁定的弹药会自动从目标弹药扣除。
- 写回按算子 → 标记顺序执行并逐项记进度：某步失败时 `result` 保持 `done`、决定与骰点不变，`res.writeback.ok=false` 且 `res.retry=true`；调用 `panelRuntime:retryWriteback()` 只补做未成功项，不重掷、不重复已写入项。重复点击同一选项返回 `duplicate`，不会再次回写；改选被拒。待重试写回完成前 `present` 会拒绝新面板（返回 `{ok=false, retry=true}`），避免覆盖未完成的回写。
- `onSave` 返回包含面板待决/已完成行动、已发生骰点、算子与标记状态、公开日志及待重试写回的 JSON 字符串；挂接 `adapterInstance` 时一并保存适配器快照。`onLoad` 恢复同一决定并重绘面板，不重放写回、不写文件；旧适配器单存档仍转交 `adapter:onLoad`。适配器加载成功但未提供 roster 快照时，会将保存的 `rosterState` 原地写回现有名单表。
- `panelRuntime:undoLast()` 仅在最近一次写回完整成功后可用：按快照回退算子兵力/阵型/朝向/翻面、标记增删、弹药、待决行动决定与日志；公开骰点保留在日志与行动上，重做同一决定复用原骰点。写回未完成时要求先重试。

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
| `panel.render(result, opts?)` | `session` 的任一结果；可选 `color`／`background`／`panelId` | `{xml, buttons, callback, actionId, side, color, panelId}`；带作答方强调色 |
| `panel.dispatch(action, event, session)` | 行动／越界记录、模拟回调 `{name, value, side, answer?, reason?}` | 交给 `session` 相应接口并附上最新 `result` |
| `assembly.new(opts)` | `session`、`panel`、`runtime`、可选 `sideColors`、`units`／`markers`、`adapterInstance`、`rosterState` | 真实面板装配实例 |
| `assembly:present(action/violation, opts?)` | 行动、越界记录；可选 `effects` 覆盖 | 写 XML、显示面板并返回 `{ok, xml, result, color, buttons}` |
| `assembly:onButtonClick(player_color, value, id)` | TTS 按钮回调参数或事件表 | 鉴权→`panel.dispatch`→回写；返回最新 `result`、`writeback`、`panel` |
| `assembly:retryWriteback()` | — | 只重试未完成的回写项，保留已定决定与骰点 |
| `assembly:roll(tens, ones)`／`assembly:spendAmmo(n)` | 双骰／弹药数 | 在动作会话上记录并写入公开日志／弹药锁定 |
| `assembly:undoLast()` | — | 回退最近一次完整行动（算子／标记／弹药／决定／日志），保留公开骰点 |
| `assembly:onSave()`／`assembly:onLoad(saved)` | —／存档字符串或表 | 面板与适配器状态序列化／恢复，不覆盖用户存档 |
| `LAB.installPanel(opts)`／`LAB.createPanelRuntime(opts)` | runtime 与分色配置 | 创建 `LAB.panelRuntime`，接入 `labPanelClick` 与 `onLoad/onSave` |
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

`tools/build.py` 按作品 `manifest.json` 把选定文本／表数据嵌入 `Global.lua`：`LAB.files` 保留文本、`LAB.documents` 保留解析后的 JSON、`LAB.index` 列出条目；数据可配置在 manifest，图片、PDF、原始存档会在构建时被拒绝。生成的顶层 `onLoad / onSave / onObjectPickedUp / onObjectDropped / onClick / labPanelClick` 包装统一经过 `LAB.onGlobalEvent`，并兼容 `onObjectPickUp / onObjectDrop` 拼写；若包内原有同名回调存在，会继续调用。构建包同时暴露 `LAB.assembly` 供 `LAB.installPanel` 使用。

## 规则模块装配边界

`LAB.assault` 保留通规突击状态机，`LAB.title_assault` 单独提供作品格边等修正工厂；既有 `LAB.assaultCombat`、`LAB.assaultMelee`、`LAB.reform` 保留。通规剧本注册表 `LAB.scenario` 与作品装配 `LAB.title_scenarios` 分离；`LAB.newScenarioAssembly(opts)` 注入通规注册表，不默认使用虚构剧本、不生成真实格边索引。未掌握原始数据时显式报缺。

## 验收对照

- **T17** 剩 2 MP 走 3 MP（规则 13.1.1）、堆叠上限 6 将有 7（规则 11.1.4）：面板显示差额与规则；取消、改动不改局面；确认覆盖必须带原因，局面按原始花费／实际单位落实，日志记下差额、规则、原因且只作用于本次冲突，后续反应与结算继续。
- **T18** 玩家自行更换行动单位、判定视线、推进到剧本末回合：不设行动权锁、不出现 LOS 对话框、不自动判定胜负。
- **T20** 模拟 `choice`、`missing`、`done` 三类结果驱动 XML 面板与回调：保存再加载回到同一决定与待恢复步骤；重复点击、重掷、重扣弹只生效一次；标记丢失后修复不重算。

测试见 `tests/tts/reactions.lua`、`tests/tts/adapter.lua`、`tests/tts/assembly.lua`、`tests/tts/global.lua` 与 `tests/test_tts.py`。本地验证：

```sh
python -m unittest discover -s tests -p "test_*.py"
python tools/build.py --title moscowa
lua tests/run.lua
```

## 射击后士气交接

同时射击损失面板完成后，普通单算子步兵的伤亡士气事件可通过 `LAB.presentFireMorale(playerColor, {event_id=..., dice=..., context_reviewed=true, evidence=..., modifiers={{source=...,value=...}}})` 提交。**实机面板入口（脚本自动掷骰）**：双方都点「确认」后点「同时结算（15.5）」，脚本立即代掷每一发射击的 2d6（`fire|roll:<guid>` 同样的 `firePhaseDispatch("roll")`），逐发自动统一结算→「落实」→「知道了」；随后自动代掷所有必需的战后士气检定（按 `batch.final.followups.morale` 事件顺序，按“无额外修正”提交 `presentFireMorale`，逐个「落实」→「知道了」），一次跑完射击相关检定，人在中间不用填骰点。掷骰走 `math.random`，`Global.lua` 加载时显式 `math.randomseed`（`os.time`／`os.clock`／表地址混合，取不到时回退固定常数），不依赖 TTS 是否自动播种——否则读档后骰序会重复。任一步被拒（如自掷双骰非法）立即停下，阶段条写「自动结算未完成：<原因>」，落在逐项掷骰屏（带输入框可手填 `51` 或 `5,1`）或原动作面板上按提示继续。自动全部完成后，常驻阶段条切到「射击节（15.5）· 战后收尾」屏，逐项列出 `fire_flow.outstanding()` 还拦着的待办，按需给按钮：① **必需士气事件**——脚本代掷双骰并自动落实（按钮动作编码 `fire|morale:<event_id>`，点一下即代掷并按“无额外修正”提交，失败写 `dice_input_invalid`／原因留在屏上）；有额外情境修正时仍用上面的接口手工提交。② **零兵力待移除**——伤亡落实后 `strength==0` 的单位，先把算子拖到盘外，再点「移除 <单位>」（`fire|eliminate:<guid>` → `firePhaseDispatch("eliminate")` → `presentElimination`）。③ **弹药耗尽的完整弹药车待撤回炮连栏**（18.14.1）——把弹药车拖到本方炮连栏（盘外），再点「撤回 <单位>」（`fire|retire_caisson:<guid>` → `firePhaseDispatch("caisson_retire")` → `presentCaissonRetirement`，证据记「射击节面板：完整耗尽弹药车退至炮连栏（18.14.1）」）。按钮不检查玩家是否已拖走算子，仍由既有 `presentElimination`／`presentCaissonRetirement` 校验盘外位置，未拖走时留在屏上并写 `…未通过：<原因>`。全部待办检定/确认后收尾屏退场回到阶段条，可重新开新射击节（普通单发→士气检定链实机已验；移除/撤回按钮走离线真实 `firePhaseDispatch` 链，待实机过）。检定事件来自 `LAB.presentFirePhase().followups.morale`；调用方必须核实除伤亡与当前混乱/PGD状态外适用的其他士气修正，明确没有额外修正时传空列表并记录依据。掷骰、检查结果与修正被锁定，只有该方确认面板才回写士气状态；重复提交、存档、重试及撤销不重掷。缺少资料、算子状态变化、非空射击结果位移/变阵、已消灭算子和多算子堆叠不自动结算。未完成的必要士气或非空射击结果移位记录阻止开启新的射击环节。整堆士气部分通过/部分失败产生的战后位移（20.1.1，`fireFlow.displace`）在收尾屏有面板入口：待办清掉后逐项列待位移单位并给「位移 <单位>」按钮（`fire|displace:<event_id>|<guid>` → `firePhaseDispatch("displace")` → `presentFireDisplacement`；目的格候选与影响区由面板按真实盘面算：`api.ensureTitleMap("raw")` + 按 `adapter.positions` 过滤后的 `api.boardZones`，并固定排序防止两次提交快照不一致）。有多个更远候选时切到「射击节（15.5）· 战后位移方向」屏按 13.2.4 选目的格（`fire|displace_to:<event_id>|<guid>|<hex>`，带 `fire|displace_back` 返回）；选完自动以 `propose_opportunity=true` 提出拟位移（11.1.5.1）。待防守方表态时收尾屏写「拟位移至 <格>，等待<防守方>决定机会反应」并只给「<防守方>放弃机会反应 <单位>」按钮（`fire|displace_decline:<event_id>|<guid>` → `presentFireDisplacementDecline`，只有真实机会来源所属方点得动，10.1.3）；放弃后再点「位移」才落实。点位移/放弃的玩家不对会被拒并把原因写在屏上（`wrong_or_unmapped_displacement_player`／`wrong_or_unmapped_displacement_reaction_player`）；位移被拒写「位移未通过：<原因>」。位移保持兵力/当前秩序/朝向/阵型，落实后登记到 `fireBatch.displacements`，全部处理完收尾屏退场；可「撤销上一步」回到待位移再重新落实同一动作。机会射击真正开火仍不可用（收尾屏只提供防守方放弃）。兵力为零的步炮算子不得执行规则移动；整堆叠检定与环境修正自动获取尚待接入。脚本自动掷骰以 `tests/tts/fire_auto_resolve.lua`（真链：两单位互射 → 代掷两发 → 代掷两项士气且顺序按 `followups.morale` → 自动落实/写账/撤销栈）、`tests/tts/fire_phase_entry.lua`（假 dispatch 链：非法骰停住、断点续跑、收尾屏士气按钮也代掷）覆盖；位移面板入口与显式播种以 `tests/tts/fire_displacement_panel.lua`（真实图包地图 009.008/008.008：离开影响区 → 方向屏 → 返回 → 选格 → 拟位移提案 → 错方拒绝 → 防守方放弃 → 位移落实 → 撤销重做；不离开影响区直连；`math.randomseed` 被调用）覆盖。

## 骑兵通规与冲锋结束

生成包暴露合并后的原作者通规 `LAB.cavalry`（19.1–19.19），未改变核心源码。已完成并由玩家核对的冲锋阶段，可按阵营在 `LAB.presentCavalryComplete(playerColor,{phase_id=...,side=...,units={{guid=...,melee=true,charge_kind={cavalry=true},steps_completed=true,marker_flipped=true,evidence="..."}}})` 登记一次：每个算子需要真实绑定和已知备战度、强度、冲锋标记状态。核心 `completeCharges` 计算结果，面板确认才回写；阶段 ID 必须在同一局唯一，存读、冲突、重试与撤销受保护。玩家实际翻转冲锋标记后才提交明确凭证，程序记录 `charge_flipped` 而不盲目旋转实体。此入口不是冲锋流程的自动替代：宣告、移动、反应、近战、集结及重整移除仍待逐步连接，不能用该凭证伪造完成。

## 零兵力算子移除

步炮骑兵强度归零后不能再宣告移动或自由入格。所属方将实际实体摆至已校准地图外（保留对象与 GUID，不销毁），调用 `LAB.presentElimination(playerColor,guid)`，确认面板后清除占位、堆叠索引并保存 `removed=true`。物理位置不明、仍在图内、未完成移动、尚未落实射击损失均显式拒绝；失败可重试。单算子同时射击若已被消灭，相关士气与结果变阵不再强行检定；原事件留档。撤销移除时把算子放回原格且恢复待结算，重新确认前须再次摆至地图外。实际物件未经过实机验收，需在图包副本用真实校准与算子绑定核对。

## 离开影响区与机会反应

步兵和徒步炮兵首步欲离开敌方影响区时，适配器根据实际移动预检挂起。所属玩家先用 `LAB.presentLeaveZoneMorale(playerColor,{dice=...,context_reviewed=true,evidence=...,modifiers={{source=...,value=...}}})` 检定（10.2.2）；规则理由及当前混乱/PGD修正合并，不默认非伤亡的环境修正。失败写入状态且禁止移动，已混乱失败登记溃退待办。成功仍不花费 MP，纯机会射击窗口由有资格的防御方经 `LAB.presentOpportunityDecline(playerColor)` 明确放弃（不同方不得代选），再次落子才消费与原行动、步号、格、来源和单位状态匹配的持久凭证。机会射击真正开火、骑兵反应、溃退实体位移与堆叠士气仍须进一步接入；未具备相应结果时移动保持挂起。

普通单算子步兵的实际机会射击入口：`LAB.presentOpportunityFire(playerColor,{dice=...,context_reviewed=true,evidence=...,additional_dice_shift=0,decline_others=true/false,shooters={{guid=...,target_facing="front"}}})`。仅能选择当前原格机会射击来源中相邻的良好秩序单格步兵；剩余来源必须显式放弃，双方不得代选。实际校读表给出合并火力，通规 15.6 减半，不消耗炮兵弹药（本切片未接炮兵）；即时伤亡由移动算子承担。必要时所属方用 `LAB.presentOpportunityMorale(playerColor,{dice=...,context_reviewed=true,evidence=...,modifiers={...}})` 按伤亡事件检定，失败混乱并按 12.11.2 将剩余 MP 减半；实际再次移动时仅消费匹配的持久凭证。非普通射击、密集目标、炮兵/骑兵反应、复合堆叠仍显式缺项；零兵力不能移动，先结束其移动再按零兵力移除流程处理。

## 普通炮兵短程火力战

`LAB.beginTitleFirePhase` 可加入已放列良好秩序的单格炮连（`artillery_state="deployed"`；明确棋子短程印刷火力、最大射程、印刷近战、国籍、口径、是否骑乘、初始与当前兵力）。调用方选择固有补给 `supply={source="inherent",context_reviewed=true,evidence=...}` 或弹药车 `supply={source="caisson",guid=...,route={炮格,...,弹药车格},forbidden_edges={...},zoi_hexes={...},context_reviewed=true,evidence=...}`。校读表核验短程 1–2 格及弹药车徒步/骑乘半径，地图核验路线连续、实际已登记敌棋位置，以及调用方核过的禁止格边与影响区；缺项明确阻止。通规负责兵力比例火力、炮兵射击计划、相邻抵近两列及扣弹；同环节多炮共用弹药车时先预留，结束面板一次性扣除来源弹药，记录耗尽来源，保存、重试、撤销和重复确认受保护。仅普通短程对单格步兵，炮兵合射/反炮兵/中远程跳弹/耗尽 AAW 实体移往炮连栏及补给恢复待后续接入，不把短程当完整炮兵程序。

普通炮兵机会射击也通过 `LAB.presentOpportunityFire`：在炮兵来源项传与短程火力战相同的 `supply`，先核验实际补给路径和可用弹药，再与所选步兵/炮兵并合火力、减半且相邻加两列；任何情况下本次机会射击不扣弹。供应来源及其快照持久记录，阻断空弹或失效供应的机会射击。仍不覆盖复合堆叠、特殊炮兵和反炮兵目标。

## 普通突击宣告与第一轮接近/抵抗

`LAB.presentAssaultDeclaration(playerColor,{id=...,attacker=GUID,defender=GUID,context_reviewed=true,evidence=...})` 针对单格横队/纵队步兵营或团（良好秩序且无特殊情形），根据实际登记的敌战斗算子算最近敌距离而非只算目标距离，确认后登记突击/目标旗标，避免进入普通火力战。玩家按规则移动至目标邻格；`LAB.assaultStatus(id)` 从真实通规状态机确定下一待决阶段，未到接触位置不允许接近检定。
`LAB.presentAssaultCheck(playerColor,{id=...,step="approach"|"resistance",dice=...,context_reviewed=true,evidence=...,general_morale_modifier=...,target_higher_terrain=true/false,frontal_contact_confirmed=true,target_facing="front"|"flank"|"rear",resistance_die=...})` 接通单算子第一轮检定，按实际兵力、显式部队 `assault_style`、玩家核对的地形/角度及修正走通规；进攻先接近、防御再抵抗，抵抗通过才使用防御位移 D6。若所有进攻者接近失败，防御仍须检定但失败不混乱；骰点和结果不可重复改掷。当前通规状态机在实际待完成的火力交换阶段显式暂停，复合堆叠、预备、撤退/推进、特殊建筑和后续近战不可伪造完成。

首轮普通良好秩序步兵可继续由双方分别 `LAB.presentAssaultFireRoll(playerColor,{id=...,role="attacker"|"defender",fire=true/false,dice=...})` 提交本方骰点（不在防御方正面时确认不可射击，不得代掷）。随后进攻方 `LAB.presentAssaultFireExchange(playerColor,{id=...,context_reviewed=true,evidence=...,additional_dice_shift=0})` 以真实校读火力表进行冻结、双向交换、接近/抵抗成功时加倍，一次同步落实双方伤亡。按 16.1.1 3b，突击参与单位不对该火力伤亡进行士气检定，底层事件保留以供核对。进攻方 `LAB.presentAssaultMelee(playerColor,{id=...,dice=...,context_reviewed=true,evidence=...,commander_dice_modifier=...})` 使用原印刷近战值和当前兵力、攻防伤亡骰移及抵抗所得左移，真实近战表结果记录后进入待落实阶段。当前实现仅普通双方存活且良好秩序的单算子；混乱火力/特殊建筑、结果落实/位移、预备第二轮仍显式挂起，尚不自动结束突击。

第一轮普通单算子 AD#/DD# 畏缩结果可由失利方调用 `LAB.presentAssaultResult(playerColor,{id=...,context_reviewed=true,evidence=...,choices={...},zones={...},harassment_clear=true,edge_review=...})`。已校读普通地形及核实格边由移动核心检查 13.2.4 撤退优先序；若有多个合法格，返回待玩家选择的格，不代选。撤退离开已核敌影响区按 10.5 扣兵力点，畏缩陷入混乱，确认面板经已校准位置实际放置实体后才更新占位与兵力，可重试、存读和撤销。结果为进攻方畏缩且目标仍被防御方占据时，进攻方再确认 `LAB.presentAssaultCleanup(playerColor,{id=...})` 清除突击标记，状态才为完成。防御方畏缩后的推进冲力、溃退/投降、撤退遇复合堆叠或导致全灭、骚扰、第二轮和特殊地形仍挂起，未校路径不猜。

普通单格横队骑兵冲锋：`LAB.presentCavalryCharge(playerColor,{id=...,turn_id=...,guid=...,target=...,keep_readiness=false,context_reviewed=true,evidence=...,zone={{hex=...,depth=...}},candidates={{guid=...,selected=true/false,front=true/false,los=true/false}}})`，明确玩家核对的冲锋区和目标选择，实际格网验证深度、前方和占位，原核心验证资格/目标/六步程序，同回合声明过的目标不重复。确认后该骑兵不能以普通移动绕过冲锋。`LAB.presentCavalryChargeMove(playerColor,{id=...,path={...},zones={{guid=敌方GUID,hex=...}},context_reviewed=true,evidence=...,reaction_clear=true,frontal_contact_confirmed=true,edge_review=...})` 核实际已校读普通平地及格边、逐格连续、5 MP 上限、占位/影响区；任何需其他反应或特殊地形显式阻断；面板确认后实际放置接敌并持久记录。防御方可以通过 `LAB.cavalryChargeStatus(id)` 查看作者模块给出的可选反应，普通单格步兵明确选抵抗时调用 `LAB.presentCavalryResist(playerColor,{id=...,choice="resist_roll",dice=...,defensive_die=...,context_reviewed=true,evidence=...,modifiers={...}})`，通过真实士气及 19.6 获取状态、火力倍数与防御偏移。后续防御火力、方阵尝试、骑兵近战/追击/集结仍待接；已有阶段化冲锋不可用手填完成凭证绕过。实机未测试。

抵抗后普通良好步兵可用 `LAB.presentCavalryDefensiveFire(playerColor,{id=...,fire=true/false,defender_front_verified=true/false,dice=...,context_reviewed=true,evidence=...,additional_dice_shift=0})`，真实校读骑兵火力防御与步兵火力值，抵抗通过的倍数，按 19.1.2 即时写回伤亡、每点伤亡近战骰 -6。然后普通正面冲锋 `LAB.presentCavalryMelee(playerColor,{id=...,dice=...,context_reviewed=true,evidence=...,target_direction="front",time_of_day="day",leader_modifier=...})`，计算最后连续直线至接触的格数、短冲锋、保持备战、时段、长枪与兵力比例影响；真实作者赔率与近战查表接口使用通规已转录但尚待最终校读的近战矩阵（明确标记），记录结果而不捏造退移或追击。仅存活良好单格骑兵、普通形成步兵、正面、无特殊修正；方阵、混乱防御火力、溃退/弹回/追击与集结仍待落实。

普通 AD#/DD# 骑兵近战畏缩可由失利方调用 `LAB.presentCavalryOutcome(playerColor,{id=...,context_reviewed=true,evidence=...,choices={...},zones={{guid=...,hex=...}},harassment_clear=true,edge_review=...})`，与步兵突击共享已核实际撤退优先、地形与离影响区损失及实体回写。若为攻方畏缩，按 19.12 不得重新集结；在玩家实际翻转冲锋标记后 `LAB.presentCavalryFinish(playerColor,{id=...,marker_flipped=true,evidence=...})` 从阶段化结果调用作者完成规则，处理 19.15.2 保持备战度仅免近战一级、普通冲锋仍减一级，清冲锋待决旗标。防御方畏缩后的骑兵推进/追击、召回、弹回、溃退、投降及其他可集结情形仍待接入，不能提交任意完成凭证代替。

## 普通直线中/远程跳弹

`LAB.beginTitleFirePhase` 炮兵射手可声明 `ricochet={direction="SE",context_reviewed=true,los=true,evidence=...}`，普通直线初始目标须在弹道第3格（18.9.1）；前置格与格边明确已核。按实际地图邻格逐格延伸至射程上限或专规终止地形，原专规模块处理斜坡阴影与阻断。登记所有实际受影响的普通单格步兵（包括友军），每一格调用 `LAB.resolveRicochetAttack(playerColor,{id=...,guid=炮GUID,dice_by_hex={["格"]=骰点}})`；阴影/空格/终止后的格不掷骰，按校读射程和炮连当前兵力重算中/远程火力。整条弹道只预留一点弹药（只写在弹道第一格，18.9.6），可与不重叠的普通火力同一快照结算；结束面板才落实全体伤亡、弹药并生成士气待办。

18.9.4 的初始上坡例外由 `ricochet.initial_target_index`（缺省 1）指出初始目标在弹道里的位置：该格为上坡时不终止弹道，返回 `stop_waived_by="18.9.4"` 留痕。18.9.5 的格脊半火力由调用方在弹道条目声明 `ricochet.trajectory[i].ridge={hex=共用格脊的另一格,target_guid=该格单位}`，两格须互不相同且各要一颗骰；核心对两格各做一次火力攻击并各按 ½ 火力选列（`half_firepower`／`firepower_used` 可查），弹药仍只在第一格计一点。地图侧的格脊字段目前只有剧本覆盖 `kind="ridge"`，数值边表没有 `ridge`，故 `ridge_verified` 只有地图 `crossing` 确实给出 `ridge==true` 时才为真，否则记 `ridge_source="caller_declared"`，不按几何反推。18.9.8 的交汇弹道允许不同炮连的弹道登记同一格（同一炮连的同一弹道重复登记仍拒绝），该格按弹道条数各挨一次打，见 `tests/titles/moscowa/ricochet_crossing.lua`。当前不覆盖特殊目标与堆叠目标；元数据未核的格边与水库地形明确阻断，不当成可通行。未实机验证。

## 普通同阵型步兵受击堆叠

`LAB.beginTitleFirePhase` 的目标可提供 `{guid=顶层GUID,facing="front",stack={顶层GUID,下层GUID,...},stack_order_reviewed=true,stack_evidence="玩家核实自上至下顺序"}`。现仅普通平地、同侧同朝向同横队/纵队、良好步兵营，无领导/支援单位或其他占位；核对已校读堆叠表上限、实际占位、明确的国籍/军团/老近卫军属性。堆叠受普通单算子射击，核心按顺序分配损失，整个环节一起回写。玩家用 `LAB.presentFireMorale` 确认堆叠一次双骰，自动计算无将领堆叠及建制修正；额外情境修正须逐单位 `{unit=GUID,source=...,value=...}`，禁止重复来源。部分通过时记录必须位移单位，禁止跳到下一火力环节；由失利方通过下述位移面板落实，不自动替玩家选择位置。全灭单位必须先完成实体移除再检定幸存者。堆叠作为射手、混合兵种及跳弹叠加目标仍明确不支持；未实机验证。

`LAB.presentFireDisplacement(playerColor,{event_id=...,guid=...,to=目标格,context_reviewed=true,evidence=...,zones={{guid=敌方GUID,hex=影响格}},charge_zone_clear=true,edge_review=...})` 从已经落实的混合士气事件选择秩序最差/最近进入者，使用 13.2.4 优先级；不提供目标时返回合法选项，不能任意跨格。11.1.5 位移保持兵力、当前秩序、朝向、阵型，不套用畏缩的 10.5 损失。检查机会触发，存在反应或冲锋区未核明时阻断；目前仅明确无机会反应的空普通目的格，目的格堆叠违规、反应结算/自动溃退等仍挂起。面板经校准实体移动后确认收据，失败可重试、存读、撤销；全部待位移处理才允许下一环节。现阶段同一堆叠只能接受一个普通射手的攻击，多重事件待顺序结算接入。未实机验证。

## 普通突击成功后推进及冲力

普通 DD# 防方完成实际畏缩后，`LAB.presentAssaultAdvance(playerColor,{id=...,context_reviewed=true,evidence=...,zones={...},charge_zone_clear=true,momentum_die=...,edge_review=...})` 验证原目标格已腾空及原撤退记录，攻方必进初始格并变混乱，不扣 MP。若初始格不在已核敌方影响区内，按已校读 16.9.3 冲力表掷一骰；沿原撤退路径的空普通格前进，每格由核心向防方分配一点损失，进入影响区即停；已在影响区内不掷骰。当前仅实际同正面路径、无需改向、未接触仍存活防方、无机会反应、无新堆叠冲突；变向、追至防方当前格或消灭、特殊地形及机会反应等明确阻断，未实机测试。确认实际实体放置成功后才允许清理突击旗标。

## 骑兵获胜后的普通推进、召回、追击和集结

普通 DD# 守方完成畏缩后，攻方调用 `LAB.presentCavalryAdvance(playerColor,{id=...,context_reviewed=true,evidence=...,zones={{guid=敌GUID,hex=影响格}},charge_zone_clear=true,edge_review=...})`；依据作者 19.10 核心，实际进入腾空目标格、先陷入混乱，保持兵力，只有实体放置成功才进入召回。随后 `LAB.presentCavalryRecall` 提交同样核实的事件与影响区上下文、`attempt_recall=true/false`；选择召回时提供 `recall_die=1..6,nationality=实际单位国籍,recall_group=校读表对应国籍行,guard=true/false`，现仅明确法国/俄国/萨克森单算子且无将领，依据校读表与近卫修正，确认后骰点不能重投。成功直达集结；失败或未召回需 `LAB.presentCavalryPursuit`，按已存撤退路径、最多三格、实际空普通格同正面路径，遇敌骑兵影响格即停，轻骑兵额外一点损失；不存在追击路线或触发机会、追至目标尚占据格、消灭目标、需改向等明确挂起而不制造位移。起始即在骑兵影响区则不追击。 `LAB.presentCavalryRegroup` 提交核实上下文及 `path={...}`，最多 5 MP，允许空路径明确放弃；只核实实际空普通格、同正面、无影响区/机会反应，未处理转向或特殊移动。这之后按原备战度逻辑与翻转标记面板结束，未实机测试。

## 普通步兵突击投降

AS/DS 普通单算子近战结果由失利方 `LAB.presentAssaultResult` 确认，核心判投降后兵力写零、投降方突击标志清除，状态 `surrender_removal`。必须由拥有方实际将棋子移出已校准地图、调用 `LAB.presentElimination` 验证并确认后，才继续攻方投降清理或防方投降推进。原实体保留、可撤销，不以零兵力记录假装已移除。防方投降后的占领与冲力表零推进分支已连接；若需任意方向冲力、实际新地形等仍显式挂起。未实机验证。

## 普通步兵近战溃退

AS/DS 之外，普通单算子 AR/DR，或原本混乱且结果要求畏缩时，`LAB.presentAssaultResult` 从实际通用面印制移动率 `printed_movement` / `printed_mp` 取得 1.5 倍（四舍五入）配额，按真实核实格边和撤退优先序消耗（不使用原环节剩余MP），形成 PGD 单格全向、剩余 MP 归零。依据已核影响区按 10.5 扣损，实际移动确认后才清理或进入防方溃退后的推进。只支持全部用尽配额且全程距最近敌方不足15格、无友军占位/骚扰/地形缺项的情况；达15格寻掩蔽、无路投降、地图外消灭、撤退伤亡全灭明确保留待办，未实机验证。

## 两轮普通突击（双方放弃预备队）

第一轮近战表空白，由攻防双方按序通过 `LAB.presentAssaultReserveDecline(playerColor,{id=...,role="attacker"/"defender",decline=true,context_reviewed=true,evidence=...})` 明确放弃投入；不得直接跳过，非放弃的实际预备队移动/加入堆叠仍待专门处理。双方确认后进入第2轮，所有检定、火力骰、同时交换、近战、结果及需要的推进均在原入口传 `round=2`（不传仍为第1轮），本轮先抵抗后接近，核心忽略已撤接近距离修正，实际双方新骰与损失单独记录；双方未投入时强制查火战栏。第二轮空白直接清理，没有第三轮。仅双方存活普通单格单算子，混乱火力/新增堆叠等仍阻断；未实机验证。

## 完整耗尽弹药车退至炮连栏与再补给

真实火力批次扣除最后一发之后，弹药车必须离开棋盘进入炮连栏。拥有方实际放置在已校准棋盘外、确认炮连栏位置后调用 `LAB.presentCaissonRetirement(playerColor,{guid=...,battery_box_verified=true,evidence=...})`。仅由已落实火力消耗所致、非残骸的完整弹药车可移入栏，保留实体、逻辑退场，未确认前不可开启下一火力环节。莫斯科瓦专规6.12/通规18.14.3.2，普通30年规则重整阶段 `LAB.presentCaissonResupply(playerColor,{guid=...,turn_id=...,phase="reorganization",dice=...,edition="30_year",ordinary_resupply=true,context_reviewed=true,evidence=...})`，完整炮连栏弹药车每回合一次独立D6，5/6成功，失败不能重投，成功仍处于栏中等待下次增援签、未返场前不可供弹。实际返场按下述入口完成；固有弹药再补给及夜间剧本特殊补给仍待核实接入。未实机验证。

`LAB.presentCaissonReturn(playerColor,{guid=...,resupply_turn_id=...,draw_id=...,phase="reinforcement",next_draw_verified=true,station_hex=...,station_verified=true,station_side=...,station_corps=...,imperial_guard=false,context_reviewed=true,evidence=...})` 从成功再补给收据验证下次增援签，军团、阵营及空普通格站点必须经玩家核实；4.17 补给站按道路文字描述，真实地图坐标尚待校读，不自动猜址。按18.14.1 恢复法国帝国近卫军16发、其他12发。实际核对仍位于炮连栏，面板成功放置站点后才恢复占位和弹药，失败重试、撤销回原实际栏位，重复不再补给。尚不支持有占位的站点或特殊补给，未实机验证。

## 特殊位移机会反应的双方明确弃权

位移经 `LAB.presentFireDisplacement` 核实会触发机会反应时，原入口保持阻断。拥有方可在同一完整请求中提供 `propose_opportunity=true`，面板确认拟移动路径并锁定实际来源与全棋盘快照，不移动。另一方（真实机会来源所属阵营）使用 `LAB.presentFireDisplacementDecline(playerColor,{event_id=...,guid=...,decline=true,evidence=...})` 明确放弃全部该次机会反应并确认。移动方再提交相同原请求即可落实；不能删改来源、目标格或占位来绕过，未确认不动。该入口只实现真实选择放弃，不代替实际机会射击/冲锋；多阵营/新堆叠等仍待专门处理。

## 同格纯炮兵普通短程合射

根据18.5，同格纯放列良好炮兵、平地、同朝向同一短程目标及相同射程表时，可在 `LAB.beginTitleFirePhase` 的每个炮连声明相同完整 `stack={顶层GUID,下层GUID,...},stack_order_reviewed=true,stack_evidence=...`，校读堆叠表最多3点放列兵力，并核实每个炮连实际独立补给路径。只用顶层GUID调用 `LAB.resolveFireAttack`，核心按同格实际炮兵冻结火力值合并一次攻击，抵近 +2 列仅一次，每炮连预留一发；炮弹总数不足时整次不射而非超支或部分提交，同时面板才扣共同弹药车/固有弹药、落实伤亡和首发，可存读撤销。混合兵种同格与中远程合并跳弹仍未接入。本普通短程切片无实机验证。

## 异格邻接与将领协同炮兵合射

18.5 首段之后的三项例外在 TTS 层由 `d.coordinated={锚点炮GUID,其余炮GUID,...}` 声明（首元素为锚点，各炮连在自己的声明里写同一份列表；与 `d.stack`／`d.volley`／`d.ricochet` 互斥）。第二阶段校验要求成员全为炮兵、同侧同目标、射程表一致、**射击格互不相同**，并须给出整阶段的复核证据 `spec.coordination={reviewed=true,evidence=...}`；资格本身在开火时按地图邻接与实际将领事实复核（`generals={{guid,hex,artillery_bonus|special_artillery}}`），不成立即 `cross_hex_artillery_coordination_unqualified`，不合并、不扣弹。合格时两格（或第3项的中央将领三格）并成一次攻击、一次骰：每门炮按自己到目标格的距离取射程段，18.8 只要其中任何一门对相邻格射击整次右移两列，每门炮各自预留一发（共源者按各自份额累减），只有实际应用面板时才扣。`generals` 只用于判资格；18.5.1 的将领加成修正本身未接入本切片（`dice_shift` 非 0 直接拒绝，不当成 0 放行），核心返回的 `general_bonus_initial_only` 供后续接入时排除跳弹加成。只用锚点GUID调用 `LAB.resolveFireAttack`，用其它成员GUID提交报 `cross_hex_combined_shot_requires_anchor_guid`。见 `tests/titles/moscowa/artillery_cross_hex.lua`。未实机验证。

## 同格炮兵与横队步兵相邻合射

18.5.2 先实现精确一炮连在顶、一良好横队步兵单位在底的普通平地合射。双方声明相同已核完整栈，校读步兵18点上限、炮兵每点折算6点；目标必须相邻。横队步兵可射兵力点为校读4点上限减炮兵现兵力，并受步兵现余兵力限制。例如2点放列炮兵14火力 + 6点法国步兵的2点×3 =20，一次抵近右移2列，仅炮连耗一发。核心同格一次攻击、冻结结算并可撤销。炮兵不在顶部、非相邻、超堆叠、目标未核实、方阵及复杂混兵仍明确阻断，无实机测试。

## 步炮混堆受普通步兵火力

普通平地且同侧同阵型良好的一步兵营、一已放列炮连混堆，目标可按已核自上至下栈声明。查已校读“炮兵伴随步兵”防御行，实际密度使用步炮原兵力点不折算（15.7），堆叠合法性才按炮兵6倍折算；17.1.1.1 通过核心落实奇数点步兵、偶数点炮兵。随后全堆按真实顺序及建制/指挥修正只掷一骰；本切片普通步兵来袭，不允许炮兵反炮兵/混堆跳弹绕过爆炸规则。炮兵被迫位移及 PGD 消灭仍显式待办，未实机验证。

## 普通单炮反炮兵（18.6.1）

单个良好放列炮连、普通平地、无其他堆叠对象可按目标 `{guid=...,facing="front",counter_battery_reviewed=true,counter_battery_evidence=...}` 声明。只接受单炮短程射击；采用已校读放列炮兵火力防御行，比例≥1:3 且自然双骰65/66时按通规直接消灭该炮连，并与通常伤亡合并、不重复扣损或弹药。自然64或以下不触发。火力环节落实零兵力后，失利方须实际移出并确认 `LAB.presentElimination`，否则阻断下一批；同时普通全灭也登记必须实际移除。混堆炮兵、弹药车箱爆炸及相关相邻士气/将领伤亡、挂车炮兵、跳弹中的反炮兵仍不得借此入口绕过，未实机验证。

## 普通单算子预备队实际投入

`LAB.presentAssaultReserveCommit(playerColor,{id=...,guid=预备队GUID,role="attacker"/"defender",dice=...,path={...},zones={...},modifiers={...},charge_zone_clear=true,context_reviewed=true,evidence=...,edge_review=...})` 按攻防顺序，从真实良好步兵、初始无敌影响区、正面两格投入区、校读普通平地逐格路径/半印刷MP及相邻一轮参战单位的空目的格核验资格。核心 16.8.2 独立检定失败保持良好且留原格，成功经面板真实移动、标参与身份，锁骰、可撤销。双方实际无成功投入则走原第二轮火战入口；任一成功后明确进入 `round2_multi_unit_pending`，**新增多单位近战适配尚未完成**，阻止旧的单对单流程忽略成功加入者。加入已有堆叠、复杂占位及触发机会反应的路线仍待专门解析。未实机验证。

## 异格普通步兵联合火力（15.4.2）

多个相邻的单格普通步兵射击同一目标时，须各自在声明提供同一完整 `volley={首GUID,其他GUID,...},volley_reviewed=true,volley_evidence=...`。校验各真实射击格、目标相邻及实际正面射击弧，若横队目标存在侧射则使用侧防；核心一次合计并锁定每个射击格/一个目标格，不能把同一次攻击拆成多次骰。以首GUID提交一次攻击、统一冻结损失与首发，对同组非首GUID或缺少声明的源明确拒绝。仅普通相邻单格步兵，不代表异格炮兵将领协同与多格攻击已完备。

## 实际预备队投入后的普通两攻一守第二轮

限定攻方一个预备队成功进入独立相邻空格、守方未实际投入，两个攻击者各自独立单格且都与一个普通良好防御方互为正面，符合16.2.7.2。此形状由核心分组，第二轮 `LAB.presentAssaultMultiCheck` 先守后攻，给 `rolls={[GUID]={dice=...,general_morale_modifier=...,resistance_die=...}}` 分堆独立骰；`LAB.presentAssaultMultiFireRoll` 两方独立目标/骰（攻方两格合一骰，守方选择其中一个正面目标）、`presentAssaultMultiExchange` 同时落实（不加伤亡士气检定）、`presentAssaultMultiMelee` 联合赔率而非火战栏、`presentAssaultMultiBlank` 空白无第三轮并由原清理入口清除三个旗标。部分失败混乱火力、非空近战结果下两个攻方实体联合推进/撤退、守方也成功投入、多格、多组、不同接触朝向等仍显式待办；不允许旧单对单入口漏掉预备队。实际合成回归不等于实机验证。

## 骑兵近战空白后的普通弹回

19.9.3 空白结果后，`LAB.presentCavalryBounceMove` 确认普通可用路线及影响区、无骚扰；印刷移动力可整除3时按1/3实际非自愿撤退、离影响区扣损，不触发机会反应。实体放置后独立 `LAB.presentCavalryBounceMorale(playerColor,{id=...,dice=...,context_reviewed=true,evidence=...,modifiers={...}})` 锁定真实士气骰、调用作者 bounce；通过后混乱、禁止重新集结并进入备战度收尾。失败锁定并保留 `bounce_rout_pending`，不可重投或跳过严重混乱溃退；作者返回的剩余溃退MP与译文1.5倍减已花MP需独立复核，不能默默改作者模块。印刷MP非整除3的舍入例亦明确阻断，未实机验证。
