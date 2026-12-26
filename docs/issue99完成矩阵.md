# Issue #99 完成矩阵（本分支交付记录）

> 分支：`tts/integrate-97-98-99` · 基线：`1dcba6a` · 日期：2026-12-27
> 方案：`docs/issue99后续方案.md`
> 口径：半自动程序；凡未证明的复杂组合一律显式 fail closed，不静默套用普通步兵/单格逻辑，不产生半成品盘面写入。

## 〇、本轮（S2 第一轮共格守方堆叠 + S6 13.2.6 十五格溃退）新增

1. **S2 第一轮共格特殊建筑守方堆叠 DD#/DS 全链**
   - 规则：16.7.1 例外（特殊建筑内不畏缩；DD#/AD# 仍陷入混乱；已混乱则溃退；DS 投降）、16.6 投降移除、16.9.3.4 通用阵型/特殊建筑无冲力。
   - 实现（`tts/assault_flow.lua`）：`presentResult` 在特殊建筑 `defender_stack` 守方损失时构建整堆 `group.defender`：DD#（`noFlinch`）对整堆逐枚 patch `state="disorder"` 且校验位置/兵力不变；DS 走整堆 `remove_stack`（校验 `stack` 顺序等于 `defender_stack`）并对整堆逐枚写 `strength=0` 与 `assault_target=false`，结果带 `surrender_guids` / `surrender_order`。`M.status` 对 `surrender_order` 逐枚要求物理移除收据（`eliminate-<guid>` 收据的 `expected/postExpected` 与结果快照一致），返回 `surrender_removal` 并带 `guid`/`guids`；`presentCleanup` 对投降移除成员只校验已实际移除，对 DD 原地混乱成员保留原 `assaultBound` 校验。
   - 回归：`tests/tts/assault_flow.lua` 新增 `joined-church-first-round-DD1`、`joined-church-first-round-DS`（真实第一轮 声明→接近→自动抵抗→双方火力→近战→结果→逐枚移除→无冲力推进→清理，含存读档与拒绝 `momentum_die`）。
   - 仍未放开：守方堆叠溃退（DR，或已混乱单位再吃 DD# 转溃退）保持显式阻断 `special-building joined defender stack rout requires grouped result resolver`。
2. **S6 组结果/多堆溃退 13.2.6 十五格与寻掩蔽**
   - 规则：13.2.6（PGD 溃退达到距所有敌军 ≥15 格后用剩余移动力寻最近掩蔽；无可达掩蔽则停在 15 格处）。
   - 实现（`tts/assault_flow.lua`）：抽出 `retreatIsCover(map,hex)`（非开阔地形列表，与单目标路径一致）；`presentGroupResults` / `presentMultiRetreat` 的溃退调用带上 `stop_at_distance=15`、`is_cover`、`cover_hex`，并按 `retreatContext(...,{cover_ok=true})` 放开非开阔地形通行；`reached15`（`ended=="distance_15"` 或 `"cover_reached"`）时不再要求耗完剩余 MP、不要求中间格 <15 格，并在 `verified` 上记录 `allowance` 与 `cover_reached`；未到达 15 格的普通满 MP 溃退与其余特殊路径（留余 MP、混速共格、组特殊退移等）保持原判定或显式阻断。
   - 回归：`tests/tts/assault_flow.lua` 新增 `joined-attacker-rout-distance-15`（共格 `printed_movement=12` → 18 MP，AR 后逐格选最远方向直至 `ended=="distance_15"`、`final_distance>=15`、`remaining_mp>0`、`allowance==18`、`cover_reached==false`；同组另一堆满 MP 溃退 `ended=="mp_exhausted"`；确认、撤销重做、存读档、守方空结果、清理）。

## 一、此前 review 修复

1. **特殊建筑共格守方堆叠第一轮非空白守方损失会只改锚点**（本轮已由第〇节 1 实现整堆 DD#/DS 取代原阻断）
   - 当时修复：`presentResult` 在守方损失结果遇到 `defender_stack` 时显式阻断，阻止半成品 patch；本轮把 DD#/DS 接到整堆结算，仅溃退继续阻断。
2. **特殊建筑共格守方堆叠清理漏清底部标记**
   - 发现：单目标流程 `presentCleanup` 只清 `d.result.defender` 锚点，共格顶部被攻击方损失后的清理会留下底部 `assault_target`。
   - 修复：单目标/非多组清理分支遍历 `defender_stack`，逐个校验普通状态与 `assault_bound` 后统一清 `assault_target=false`。
3. **16.2.8 骑兵目标被 DD 畏缩混乱后绑定目标失效**
   - 发现：`cavalryTarget()` 最初只接受 `state=="good"`；骑兵被 DD# 畏缩混乱后 `declaration()` 的 `valid("assault_target")` 判定失败，`LAB.assaultStatus(id).stage` 变 nil，后续推进/清理无法继续。
   - 修复：`cavalryTarget()` 改为接受 `good` 或 `disorder`（与 `ordinary()` 一致），声明阶段仍由 `M.declare` 的 `defender.state~="good"` 拦截；回归 `cavalry-target-1628` 覆盖 DD1 混乱后的结果→推进→清理全链。

## 二、按方案切片

| 切片 | 状态 | 已实现/证据 | 未完成边界与处理 |
|---|---|---|---|
| S1 攻守双边混合 + 组外活敌 | **已实现** | 16.1.1 步骤 5d、16.2.7、16.7、16.9；`groupedFireVacancy` 改为攻守双侧损失集合，`vacancyEnemyInfluenceState`/`vacancyOrdinaryInfluenceZones`/`vacancyBoardEnemyZones`/`vacancyDefenderAdvanceZones`。回归：`groups-three-mixed-as-ds-outside`、`groups-three-mixed-ad2-dr`、部分火力腾空混合结果系列。 | 无静默降级；非普通/未证明敌军仍显式阻断。 |
| S2 特殊建筑多组完整链 | **主链已实现** | `defender_stack` 共格守方声明/顺序核验、自动抵抗、6 点参与上限、Church 组 DD 原地混乱、DS 整堆移除、建筑火力腾空推进无冲力、清理。回归：`joined-church-DD1`、`joined-church-DS`、`church-partial-fire-vacancy`、`special-church-DD1`、`special-church-DS`。本轮补第一轮单目标共格堆：`joined-church-first-round-DD1`（整堆混乱不撤）、`joined-church-first-round-DS`（整堆投降、逐枚移除收据、无冲力推进）。 | 共格守方堆叠**溃退**（DR，或已混乱单位再吃 DD# 转溃退）仍显式阻断 `special-building joined defender stack rout requires grouped result resolver`；不得以此路径写入半成品。 |
| S3a 单攻方突击多格目标（16.2.7.4） | **窄形已实现** | 17 号原任务/续：`multiHexInfantry`、`defenderOrdinary`、`M.declare` 对多格守方校验 cells 合法/唯一/连续相邻/锚点包含/每格在攻方正面/无其他战斗单位占格；接近/抵抗/火力/近战按整单位合并；`presentCheck`/`combatUnit` 带 `defending_hexes`/`deployed_hexes`。回归：`multihex-defender-16274`。 | 多格守方进入 `presentGroupPlan`（如 16.2.7.3 多堆突击同一多格单位）仍被单格组计划拒绝；推进收拢仅走原单格目标/收拢路径，未补专门多格组结果回归。 |
| S3b 多格攻方打两个目标（16.2.7.1） | **未实现（显式阻断）** | `core/an_xxx/rules/assault_melee.lua` 已支持 `attacker_melee_divisor`（默认 1，非正数 invalid）及 core 单测；TTS 对 multi-hex attacker 显式返回 `16.2.7.1 multi-hex attacker split-target assault resolver required`；回归 `multihex-attacker-split-pending`。 | 需要多目标组模型、每目标独立检定/近战、合计损失、全部腾空才推进、单路冲力与收据；未完成前 fail closed。 |
| S4 预备队与推进复杂机会反应 | **部分完成，复杂项显式阻断** | 已具备单步预备队机会反应七类结果、召回成功/失败、原投入中断等既有回归；本轮未扩大复杂路径。 | 多步路径/多反应源/转向冲力/多侧/共格骑兵等仍为 `reserve opportunity reaction pending`、`fire vacancy opportunity reaction resolver pending`、`multi-side advance opportunity requires resolver` 等；原因：统一机会反应收据模型与规则逐条核对未完成，归后续切片，显式阻断。 |
| S5 特殊阵型、失序、骑兵目标 | **窄形已实现（16.2.8 骑兵目标）** | 普通步兵 line/column、特殊建筑 general、二轮检定失序后的部分组内火力已有回归；本轮按 16.2.8/16.5.2/19.14.7/16.9.3.5 落地**普通单堆步兵突击单算子骑兵目标**：`cavalryTarget()`（骑兵 line/column、营/团级、单格未移除、1–9 点且 `points==strength`、good/disorder、有士气；声明仍要求 good）、`M.declare` 写入 `cavalry_target`、自动抵抗（失败不混乱不给偏移，通过仍掷防御偏移骰）、守方无防御射击资格（`presentFireRoll` 拒绝 `fire=true`）、`combatUnit` 骑兵分支（`readiness/printed_movement/lance/cavalry_class`，`resisted_in_place=true` 使近战×0.5）、`presentExchange` 用 `cavalry|line/column` 防御行且把守方从防御射击查表剔除、`presentAdvance`/`presentFireVacancyAdvance` 无冲力（`no_momentum_reason="16.9.3.5"`，拒绝 momentum_die）。回归：`cavalry-target-1628`（含负例 general 阵型、>9 点拒绝；自动抵抗失败例 `cavalry-target-1628-auto`；全程声明→接近→抵抗→火力→近战→结果→推进→清理）。 | 方阵/散兵/多格混合骑兵等需按 12.9/12.10 原文逐条建立允许矩阵；资料未校读，继续 fail closed（`multi-round special terrain or disorder requires resolver`、`fire vacancy special formation resolver required` 等）。 |
| S6 组结果撤退/推进边界 | **部分完成，边界项显式阻断** | 普通地形组结果退移、占格/位移原格已覆盖的既有回归保留。本轮补 13.2.6：`presentGroupResults`/`presentMultiRetreat` 的溃退接入 `stop_at_distance=15`、`retreatIsCover`、非开阔地形通行（`cover_ok`），达到 15 格（或掩蔽）后允许带剩余 MP 停下，`verified` 记录 `allowance`/`cover_reached`；回归 `joined-attacker-rout-distance-15`（共格 18 MP → `ended=="distance_15"`、`remaining_mp>0`；同组另一堆满 MP 溃退仍 `mp_exhausted`）。 | 混速共格溃退（`mixed movement allowance joined rout pending`）、组结果特殊退移（`group special retreat requires dedicated resolver`）、退路占格（`retreat occupied hex requires stack resolver` / `group retreat occupied hex`）、位移原格被占（`displacement origin occupied`）、组/多堆溃退消灭路径仍显式阻断；需独立堆叠/掩护资料核对，归后续。 |
| S7 实机/资料验收 | **不做于本层** | 本层只做合成回归与 `tools/build.py --title moscowa`；真实多格实体、图包垂直顶底顺序、真实存档归 #100/#101 验收。 | 不在本 issue 用合成 fixture 冒充实机通过。 |

## 三、Issue #99 三条 checkbox 对照

1. **16.8 投入资格/前向区/半 MP/实际投入（含加入友堆）与双方多支独立锁定检波组合**：普通已核路径与独立锁定/顺序/存读档回归已有；复杂机会反应与未核阵型归 S4/S5 显式阻断。
2. **16.2.7 冻结实际多组、每单位不重复参与、各堆独立接近/抵抗与兵力、不同朝向、混乱/特殊阵型火力、侧背近战、多格/特殊建筑、Huzzah/冲力**：普通多组、混合方向、特殊建筑主链、多格守方窄形、16.2.8 单算子骑兵目标窄形已覆盖；多格攻方多目标（S3b）及未核特殊阵型（方阵/散兵/多格骑兵等，S5）仍显式阻断，不静默处理。
3. **各组同时火力分配目标与骰、近战批量先攻后守、共享状态、实际推进清旗、不跳过新增预备队**：S1/S2 与既有组结果链已覆盖，回归含混合 AD2/DR、AS/DS、Church 组、火力腾空与清理。

## 四、门禁结果

- `python -m unittest discover -s tests -p "test_*.py"`：Ran 32 tests，OK（skipped=1）。
- `python E:\Temp\runlua.py tests/run.lua`：全部 PASS，末尾 `LUA_RUN_OK`（含 `PASS 16.2.7.4 multi-hex defender...`、`joined special-building defenders...`、`PASS 16.2.8 cavalry target...`、`PASS first-round joined special-building defenders...`、`PASS round-2 group rout stops at 13.2.6 fifteen-hex distance...`）。
- `python tools/build.py --title moscowa`：成功，输出 `dist/moscowa/Global.lua`。
- 定向：`tests/core/assault_melee.lua`、`tests/tts/assault_flow.lua` 均 PASS（后者末行含本轮两条新 PASS 与 `ONE_OK`）。

## 五、收口判定

核心三条主链（多组同时结算、攻守混合结果、特殊建筑多组、单攻方多格守方、清理与存读档）已有真实入口回归；所有未完成边界均为显式 fail closed 且原因记录在本矩阵及方案中，不存在静默误算或半成品落盘。按 `docs/issue99后续方案.md` §1.2/§291，可将本矩阵作为 issue 评论随附后关闭 #99；issue 评论/状态变更需用户明确指示，本轮不代操作。