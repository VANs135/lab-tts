# Issue #99 完成矩阵（本分支交付记录）

> 分支：`tts/integrate-97-98-99` · 基线：`1dcba6a` · 日期：2026-12-27
> 方案：`docs/issue99后续方案.md`
> 口径：半自动程序；凡未证明的复杂组合一律显式 fail closed，不静默套用普通步兵/单格逻辑，不产生半成品盘面写入。

## 〇、S2 第一轮共格守方堆叠、S6 13.2.6 十五格溃退与收口补测

1. **S2 第一轮共格特殊建筑守方堆叠 DD#/DS 全链**
   - 规则：16.7.1 例外（特殊建筑内不畏缩；DD#/AD# 仍陷入混乱；已混乱则溃退；DS 投降）、16.6 投降移除、16.9.3.4 通用阵型/特殊建筑无冲力。
   - 实现（`tts/assault_flow.lua`）：`presentResult` 在特殊建筑 `defender_stack` 守方损失时构建整堆 `group.defender`：DD#（`noFlinch`）对整堆逐枚 patch `state="disorder"` 且校验位置/兵力不变；DS 走整堆 `remove_stack`（校验 `stack` 顺序等于 `defender_stack`）并对整堆逐枚写 `strength=0` 与 `assault_target=false`，结果带 `surrender_guids` / `surrender_order`。`M.status` 对 `surrender_order` 逐枚要求物理移除收据（`eliminate-<guid>` 收据的 `expected/postExpected` 与结果快照一致），返回 `surrender_removal` 并带 `guid`/`guids`；`presentCleanup` 对投降移除成员只校验已实际移除，对 DD 原地混乱成员保留原 `assaultBound` 校验。
   - 回归：`tests/tts/assault_flow.lua` 新增 `joined-church-first-round-DD1`、`joined-church-first-round-DS`（真实第一轮 声明→接近→自动抵抗→双方火力→近战→结果→逐枚移除→无冲力推进→清理，含存读档与拒绝 `momentum_die`）。
   - 仍未放开：守方堆叠溃退（DR，或已混乱单位再吃 DD# 转溃退）保持显式阻断 `special-building joined defender stack rout requires grouped result resolver`。
2. **S6 组结果/多堆溃退 13.2.6 十五格与寻掩蔽**
   - 规则：13.2.6（PGD 溃退达到距所有敌军 ≥15 格后用剩余移动力寻最近掩蔽；无可达掩蔽则停在 15 格处）。
   - 实现（`tts/assault_flow.lua`）：抽出 `retreatIsCover(map,hex)`（非开阔地形列表，与单目标路径一致）；`presentGroupResults` / `presentMultiRetreat` 的溃退调用带上 `stop_at_distance=15`、`is_cover`、`cover_hex`，并按 `retreatContext(...,{cover_ok=true})` 放开非开阔地形通行；`reached15`（`ended=="distance_15"` 或 `"cover_reached"`）时不再要求耗完剩余 MP、不要求中间格 <15 格，并在 `verified` 上记录 `allowance` 与 `cover_reached`；未到达 15 格的普通满 MP 溃退与其余特殊路径（留余 MP、混速共格、组特殊退移等）保持原判定或显式阻断。
   - 回归：`tests/tts/assault_flow.lua` 新增 `joined-attacker-rout-distance-15`（共格 `printed_movement=12` → 18 MP，AR 后逐格选最远方向直至 `ended=="distance_15"`、`final_distance>=15`、`remaining_mp>0`、`allowance==18`、`cover_reached==false`；同组另一堆满 MP 溃退 `ended=="mp_exhausted"`；确认、撤销重做、存读档、守方空结果、清理）。
3. **review 补测：非组多堆溃退入口（`presentMultiRetreat`）的十五格分支**
   - 发现：上一轮 review 记录该分支（与 `presentGroupResults` 同批接入的 `reached15` 判定）没有直接回归，只有共格组结果的 `joined-attacker-rout-distance-15` 覆盖。
   - 补测：`tests/tts/assault_flow.lua` 新增 `multi-attacker-rout-distance-15`（`setupMulti(id,true,"three",nil,nil,12)` 走非共格三攻堆二轮 AR：`ux`/`uz` 18 MP → `ended=="distance_15"`、`final_distance>=15`、`remaining_mp>0`、`allowance==18`、`cover_reached==false`；`extra` 6 MP → `ended=="mp_exhausted"`、`total_cost==6`；三堆各损 1、`pgd`、确认后位置/撤销回原格/重复收据/存读档/清理，末行 `PASS multi-round non-group rout stops at 13.2.6 fifteen-hex distance...`）。`setupMulti` 的 `march` 形参改为对任意 variant 生效（原本只在 `join`/`join-line` 生效，唯一原调用点行为不变）。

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
| S3a 单攻方突击多格目标（16.2.7.4） | **窄形已实现** | 17 号原任务/续：`multiHexInfantry`、`defenderOrdinary`、`M.declare` 对多格守方校验 cells 合法/唯一/连续相邻/锚点包含/每格在攻方正面/无其他战斗单位占格；接近/抵抗/火力/近战按整单位合并；`presentCheck`/`combatUnit` 带 `defending_hexes`/`deployed_hexes`。回归：`multihex-defender-16274`。 | 多格守方进入 `presentGroupPlan`（如 16.2.7.3 多堆可突击同一多格单位作为一次突击）仍被 `ordinary()` 排除并返回 `invalid group participant`（见缺口地图 #2，显式阻断）；推进收拢走单格目标/收拢路径，未补专门多格组结果回归。 |
| S3b 多格攻方打两个目标（16.2.7.1） | **未实现（显式阻断）** | 已核读 16.2.7 / 16.2.7.1 / 16.2.7.4 / 12.6.5.1 / 15.5.3 / 16.6.3；`core/an_xxx/rules/assault_melee.lua` 已支持 `attacker_melee_divisor`（默认 1，非正数 invalid）及 core 单测；`titles/moscowa/rules/fire_tables.lua` 的 `fireValue` 已支持 `shoot_cells` 分格火力（12.6.5.1 每格 4 点上限）。TTS 对 multi-hex attacker 在 `M.declare` 显式返回 `16.2.7.1 multi-hex attacker split-target assault resolver required`；回归 `multihex-attacker-split-pending`。 | 为什么仍阻断：16.2.7.1 明确了半近战值分打、每目标独立抵抗掷骰、分别近战、损失合计到最后才适用、全部腾空才可推进且两目标都空只跟进一堆——但**没有**规定一个多格攻方（整单位一次接近检定，16.4 接近修正按目标格地形/格边取值）同时打不同格两个堆叠时：整单位那一颗接近检定骰的修正取哪一个目标、结果（通过→×2 或失败→撤退/取消）如何作用到两个目标；也没有规定 16.6 防御射击/火力交换时两格目标各自的射击如何与攻方分格火力配对。按“不猜规则”保持显式阻断，需设计师澄清或勘误校读后另立切片实现多目标组模型（每目标独立收据、合计损失、单路冲力、存读档）。 |
| S4 预备队与推进复杂机会反应 | **部分完成，复杂项显式阻断** | 已具备单步预备队机会反应七类结果、召回成功/失败、原投入中断等既有回归；本轮未扩大复杂路径。 | 多步路径/多反应源/转向冲力/多侧/共格骑兵等仍为 `reserve opportunity reaction pending`、`fire vacancy opportunity reaction resolver pending`、`multi-side advance opportunity requires resolver` 等；原因：统一机会反应收据模型与规则逐条核对未完成，归后续切片，显式阻断。 |
| S5 特殊阵型、失序、骑兵目标 | **窄形已实现（16.2.8 骑兵目标）** | 普通步兵 line/column、特殊建筑 general、二轮检定失序后的部分组内火力已有回归；本轮按 16.2.8/16.5.2/19.14.7/16.9.3.5 落地**普通单堆步兵突击单算子骑兵目标**：`cavalryTarget()`（骑兵 line/column、营/团级、单格未移除、1–9 点且 `points==strength`、good/disorder、有士气；声明仍要求 good）、`M.declare` 写入 `cavalry_target`、自动抵抗（失败不混乱不给偏移，通过仍掷防御偏移骰）、守方无防御射击资格（`presentFireRoll` 拒绝 `fire=true`）、`combatUnit` 骑兵分支（`readiness/printed_movement/lance/cavalry_class`，`resisted_in_place=true` 使近战×0.5）、`presentExchange` 用 `cavalry|line/column` 防御行且把守方从防御射击查表剔除、`presentAdvance`/`presentFireVacancyAdvance` 无冲力（`no_momentum_reason="16.9.3.5"`，拒绝 momentum_die）。回归：`cavalry-target-1628`（含负例 general 阵型、>9 点拒绝；自动抵抗失败例 `cavalry-target-1628-auto`；全程声明→接近→抵抗→火力→近战→结果→推进→清理）。 | 方阵/散兵/多格混合骑兵等需按 12.9/12.10 原文逐条建立允许矩阵；资料未校读，继续 fail closed（`multi-round special terrain or disorder requires resolver`、`fire vacancy special formation resolver required` 等）。 |
| S6 组结果撤退/推进边界 | **部分完成，边界项显式阻断** | 普通地形组结果退移、占格/位移原格已覆盖的既有回归保留。本轮补 13.2.6：`presentGroupResults`/`presentMultiRetreat` 的溃退接入 `stop_at_distance=15`、`retreatIsCover`、非开阔地形通行（`cover_ok`），达到 15 格（或掩蔽）后允许带剩余 MP 停下，`verified` 记录 `allowance`/`cover_reached`；回归 `joined-attacker-rout-distance-15`（共格 18 MP → `ended=="distance_15"`、`remaining_mp>0`；同组另一堆满 MP 溃退仍 `mp_exhausted`）与 `multi-attacker-rout-distance-15`（非共格三攻堆走 `presentMultiRetreat` 同一分支）。 | 混速共格溃退（`mixed movement allowance joined rout pending`）、组结果特殊退移（`group special retreat requires dedicated resolver`）、退路占格（`retreat occupied hex requires stack resolver` / `group retreat occupied hex`）、位移原格被占（`displacement origin occupied`）、组/多堆溃退消灭路径仍显式阻断；需独立堆叠/掩护资料核对，归后续。 |
| S7 实机/资料验收 | **不做于本层** | 本层只做合成回归与 `tools/build.py --title moscowa`；真实多格实体、图包垂直顶底顺序、真实存档归 #100/#101 验收。 | 不在本 issue 用合成 fixture 冒充实机通过。 |

## 三、Issue #99 三条 checkbox 对照

1. **16.8 投入资格/前向区/半 MP/实际投入（含加入友堆）与双方多支独立锁定检波组合**：普通已核路径与独立锁定/顺序/存读档回归已有；复杂机会反应与未核阵型归 S4/S5 显式阻断。
2. **16.2.7 冻结实际多组、每单位不重复参与、各堆独立接近/抵抗与兵力、不同朝向、混乱/特殊阵型火力、侧背近战、多格/特殊建筑、Huzzah/冲力**：普通多组、混合方向、特殊建筑主链、多格守方窄形、16.2.8 单算子骑兵目标窄形已覆盖；多格攻方多目标（S3b）及未核特殊阵型（方阵/散兵/多格骑兵等，S5）仍显式阻断，不静默处理。
3. **各组同时火力分配目标与骰、近战批量先攻后守、共享状态、实际推进清旗、不跳过新增预备队**：S1/S2 与既有组结果链已覆盖，回归含混合 AD2/DR、AS/DS、Church 组、火力腾空与清理。

## 四、缺口地图逐项归因（§1.2 收口对照）

> 口径：`docs/issue99后续方案.md` §1.2——每个切片要么有实现+回归，要么显式 fail closed 并写明原因；本表逐条对应源码中的阻断字符串（`tts/assault_flow.lua`，行号会漂移，按字符串检索）。原因分类：**资料未校读**＝规则原文未给出可落地口径或需设计师澄清/勘误；**复杂模型未建**＝原文有口径但需要跨步骤的新组模型/统一收据接口，属后续切片；**归 #100/#101**＝实机/真实图包/实体验收。

| # | 缺口 | 规则条号 | 源码阻断 | 归因 |
|---|---|---|---|---|
| 1 | 多格攻方打两个目标 | 16.2.7.1 / 16.2.7.4 / 12.6.5.1 / 16.6 | `16.2.7.1 multi-hex attacker split-target assault resolver required` | 资料未校读：接近检定整单位一次但 16.4 修正按目标格取值、16.6 火力交换两目标配对原文未定；不猜规则，见 S3b 行。 |
| 2 | 多格守方进多组计划（16.2.7.3 例外） | 16.2.7.2/3/4 | `invalid group participant`（`presentGroupPlan` 的 `ordinary()` 排除 `multi_hex`） | 复杂模型未建：多格守方作单目标窄形已通（`multihex-defender-16274`），多堆同时攻同一多格单位需组计划接纳多格成员与合并格边界。 |
| 3 | 共格特殊建筑守方堆溃退（DR / 已混乱再吃 DD#） | 16.7.1 例外、16.7、16.9 | `special-building joined defender stack rout requires grouped result resolver` | 复杂模型未建：DD#/DS 已整堆落地，溃退需按堆逐枚路径+合堆规则。 |
| 4 | 预备队/火力腾空/多组推进的复杂机会反应（多步、多来源、转向、多侧、共格骑兵） | 16.8.3、16.9.4、19.x、16.2.5.3 | `reserve opportunity reaction pending`、`reserve complex cavalry opportunity pending`、`reserve non-straight cavalry opportunity pending`、`reserve path forbidden or special terrain requires dedicated resolver`、`reserve start adjacent enemy requires influence resolver`、`fire vacancy opportunity reaction resolver pending`、`fire vacancy multi-side opportunity requires resolver`、`fire vacancy special formation resolver required`、`multi-side advance opportunity requires resolver`、`advance opportunity reactions require cavalry resolver`、`assault advance opportunity resolution pending`（及 `fire vacancy opportunity changed mover...`、`cavalry contact interrupts advance...`） | 复杂模型未建：单一 `reserve_reaction` 窄窗（单步/单个正面直线轻骑/Clear）已通并有回归；统一“可被打断的移动步”收据接口是 S4 实施要点，属后续切片（旧任务 #69）。 |
| 5 | 方阵/散兵/多格混骑等未核特殊阵型、特殊地形+失序组合 | 12.9、12.10、12.11、16.4.3、16.5.2 | `multi-round special terrain or disorder requires resolver`、`multi-round special fire state pending`、`disordered stack check pending`、`disordered approach or resistance requires retreat resolver`、`cavalry contact interrupts advance; actual combat resolution pending` | 资料未校读：需先按 12.9/12.10 原文建“角色×兵种×阵型×地形×状态”允许矩阵，未核前不当作普通步兵处理（S5）。 |
| 6 | 混速共格溃退（共格堆印刷移动力不一致） | 13.2、11.1.5 | `mixed movement allowance joined rout pending` | 资料未校读：共格溃退用谁的行动力原文未校读（方案 §S6-1：只允许统一移动力则保持阻断并在 issue 说明）。 |
| 7 | 组/多堆溃退的特殊路径（损兵归零/移除、特殊退移） | 16.7.4、13.2.4、16.9.2 | `group special retreat requires dedicated resolver`、`multi-retreat special removal required`、`multi-rout seeking cover requires dedicated resolver`、`group special cover route pending`、`other multi-round result requires dedicated resolver`、`group special result pending`、`other assault result requires dedicated resolver` | 复杂模型未建：普通退移/溃退（含 13.2.6 十五格）已通；溃退消灭、寻掩蔽专用解析器未建。 |
| 8 | 退路占格 / 位移原格被占 / 加入未核堆叠 | 11.1.5、16.9.2、13.2.4 | `retreat occupied hex requires stack resolver`、`group retreat occupied hex`、`displacement origin occupied; dedicated resolver pending`、`interrupted joined-stack reaction requires shared stack resolver`、`PGD occupied hex requires stack resolver`、`occupied fire vacancy advance requires stack resolver`、`advance destination stack ... pending`、`mixed advancing joined formation requires dedicated resolver`、`interrupted special PGD removal/cover requires dedicated resolver`、`interrupted PGD cover route pending` | 复杂模型未建：撤退进友军堆/位移链/推进合堆需按堆叠顺序独立收据，方案 §S6-3/4。 |
| 9 | 推进后接触/消灭/投降后的自由冲力 | 16.9.2/16.9.3、16.9.3.5 | `momentum contact or elimination requires dedicated resolver`、`free direction momentum after surrender requires dedicated resolver`、`multi-advance edge or facing pending`、`advance requiring facing change needs resolver` | 复杂模型未建：普通单路冲力已通；接触新敌、消灭后改向、转向冲力未建。（`post assault advance not pending` 是 `presentAdvance` 的非目标轮次/非单目标/非 `post_advance` 阶段前置校验，属输入顺序门，不是缺口，不列入本表。） |
| 10 | 单目标路径的其它特殊分支（多轮非空白全堆移动、特殊阵型参与组、火力腾空后非空白残余结果） | 16.2.7、12.9/12.10 | `multi-round nonblank needs all-stack movement resolver`、`assault contact changed; special resolver required`、`group fire vacancy nonblank survivor result requires resolver`、`group fire vacancy other enemy influence requires resolver` | 复杂模型未建 / 资料未校读：仅覆盖已回归的组合，其余不静默。 |
| 11 | 真实多格实体、图包垂直顶底顺序、真实 TTS 存档 | — | — | 归 #100 / #101：本 issue 只用合成 fixture 回归，不冒充实机验收。 |

以上 1–10 项均为“请求进入该组合就会得到明确原因 + 不产生任何盘面/收据写入”的显式阻断，不存在未说明的 pending 分支。

## 五、门禁结果（2026-12-27 本轮实跑）

- `python -m unittest discover -s tests -p "test_*.py"`：`Ran 32 tests in 8.552s`，`OK (skipped=1)`。
- `python tools/build.py --title moscowa`：成功，输出 `dist/moscowa/Global.lua`。
- 定向 `tests/tts/assault_flow.lua`：全 PASS，末行 `PASS multi-round non-group rout stops at 13.2.6 fifteen-hex distance with remaining MP, mp_exhausted unchanged, duplicate/undo/save and cleanup` + `ONE_OK`。
- 全量 `python E:\Temp\runlua.py tests/run.lua`（第 78 行引入 `tests/tts/assault_flow.lua`）：全部 PASS，末行 `LUA_RUN_OK`。
- 本轮改动范围：`tests/tts/assault_flow.lua`（新增 1 条回归 + `setupMulti` 的 `march` 形参放开到任意 variant，原唯一调用点行为不变）、本矩阵；`tts/*.lua` 无改动，未触及 `<title>` 隔离约束，未运行 `ai-selfplay`。

## 六、收口判定

核心三条主链（多组同时结算、攻守混合结果、特殊建筑多组、单攻方多格守方、清理与存读档）已有真实入口回归；所有未完成边界均为显式 fail closed 且原因记录在本矩阵、方案与 issue 评论中，不存在静默误算或半成品落盘。按 `docs/issue99后续方案.md` §1.2，本矩阵随 issue 评论附上后即可把 #99 置为 Done；剩余 1–10 项属后续切片（旧任务 #69/#71）与 #100/#101。