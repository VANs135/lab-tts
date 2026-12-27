# Issue #99 后续实施方案

> 编写日期：2026-12-27
> 仓库：`E:\拿破仑兵棋\lab-tts` · 分支：`tts/integrate-97-98-99` · 基线提交：`1dcba6a`
> 关联 issue：https://github.com/VANs135/lab-tts/issues/99
> 口径：半自动程序，重点保证结算正确；增援/初设/场上单位限制可以放开，但结算、实体位置、士气、收据链和存档一致性不能跳过。未经用户明确指示不提交/推送/改 issue 状态。

## 一、当前位置

### 1.1 已有基线与回归

当前分支已把 #99 的多数“窄形”从明确阻断推进到了真实入口回归，主要包括：

- 双方多支预备队连续尝试、显式结束投入、失败不重骰、存读档不重骰。
- 独立组与共格纵队/横队预备队、纵队转横队、半 MP 路径、实际顶层检定/射击/合并近战。
- 不同接触方向、混合正面/侧背合并组、侧背近战倍率、守方无正面接触时不能防御射击。
- 普通地形与已核特殊建筑（Church）的单组/部分多组、自动抵抗、6 点参与上限、DD 原地混乱。
- 各组独立接近/抵抗骰、各组同时火力、组内损失分摊、先攻后守批量结果、实际退移/实体移除、胜组推进与清旗。
- 普通单步预备队机会冲锋的七类结果、召回成功/失败、召回成功不追击、原投入中断。
- 火力部分腾空后的独立推进；`blank + 同侧损失组`（`AS/AR/AD` 或 `DS/DR/DD`）混合战果；机会射击致死后的取消推进与实体移除。
- 16.2.5.3：`in_assault / assault_target` 不作为机会射击来源，但仍可作为影响区停止源。

这些是继续开发时必须保持的回归基线，不应在后续切片中退化。

### 1.2 收口标准

#99 不是“已有多个 PASS 就可以关闭”。关闭前应满足：

1. issue 正文三项 checkbox 对应的普通规则场景都能从真实入口走完整条收据链。
2. 下列缺口地图中的每个切片，要么已实现并有回归，要么在 issue 评论中写明“规则未允许 / 资料未校读 / 属于其他 issue”的具体原因，不能留下未说明的 pending。
3. 每个切片同时具备：规则原文依据、核心/作品/TTS 对应回归、保存恢复、重复确认/撤销/重试覆盖。
4. 合成回归通过不等于实机通过；多格实体、真实垂直堆叠顺序、真实图包存档仍需 #100/#101 口径的实机或资料核验。

## 二、缺口地图

以下行号以基线提交 `1dcba6a` 为准；后续行号会漂移，以函数名和阻断字符串为准。

| 编号 | 缺口 | 当前代码阻断证据 | 主要入口 |
|---|---|---|---|
| S1 | 攻守双边同时出现混合战果；组外仍有活敌时的火力腾空推进 | `group_fire_nonblank_pending`；`vacancySurvivorsAttackerLoss` 与 `vacancySurvivorsDefenderLoss` 互斥；`vacancyDefenderAdvanceZones` 只接受守方退移或 `assault_target` 的 good 敌 | `groupedFireVacancy`、`vacancySurvivors*`、`presentGroupResults`、`presentFireVacancyAdvance`、`presentMultiAdvance` |
| S2 | 特殊建筑多组完整链（含共格守方、火力腾空组、DS 移除、推进） | `joined special building defender requires dedicated resolver`；`groupedFireVacancy` 直接拒绝 `special_building`；`presentFireVacancyAdvance` 直接拒绝特殊建筑 | `presentGroupPlan`、`groupedFireVacancy`、`presentFireVacancyAdvance`、`presentMultiAdvance` |
| S3 | 多格单位突击（16.2.7.1 / 16.2.7.4） | `ordinary()` 排除 `multi_hex`；`combatUnit` 单格单 `hex`；组计划固定一防御堆；无半近战值与多目标合计结果模型 | `ordinary`、`presentGroupPlan`、`presentMultiExchange`、`presentGroupResults`、core `assault_melee.lua`、`assault_combat.lua` |
| S4 | 预备队与推进中的复杂机会反应 | `reserve opportunity reaction pending`；`reserve complex/non-straight cavalry opportunity pending`；`fire vacancy opportunity reaction resolver pending`；`combined... cavalry reaction requires separate resolver`；`multi-side...`；`momentum turn with opportunity...` | `presentReserveCommit`、`presentFireVacancyAdvance`、`presentMultiAdvance`、`reaction_flow.lua` |
| S5 | 特殊阵型、失序参战者与骑兵目标边界 | `presentGroupPlan` 要求所有参与者 `state=="good"` 且 `ordinary`；`presentCheck` 拒绝 `disordered approach or resistance`；`multi-round special terrain or disorder requires resolver`；无 16.2.8 骑兵目标组分支 | `presentGroupPlan`、`presentCheck`、`presentMultiCheck`、`presentMultiExchange`、`presentGroupResults` |
| S6 | 组结果撤退/推进边界：混速溃退、跨 15 格找掩护、退路占格、位移回原格被占 | `mixed movement allowance joined rout pending`；`group special retreat requires dedicated resolver`；`group/multi-rout seeking cover requires dedicated resolver`；`retreat occupied hex requires stack resolver`；`displacement origin occupied; dedicated resolver pending` | `presentGroupResults`、`presentMultiRetreat`、`presentMultiAdvance` |
| S7 | 实机/资料验收 | 多格实体、真实算子垂直顶底顺序、图包真实存档仍需真实 TTS 副本 | #100/#101 验收流程，不单独改规则代码 |

## 三、推荐顺序

| 波次 | 切片 | 理由 |
|---|---|---|
| 第 1 波 | S1 攻守双边混合 + 组外活敌 | 直接补齐 `group_fire_nonblank_pending` 的最后主分支，改动集中在 `assault_flow.lua`，验证成本最低 |
| 第 2 波 | S2 特殊建筑多组 | 现有单组/教堂基线已具备，补齐共格守方、火力腾空、无冲力与推进即可形成完整链 |
| 第 3 波 | S3 多格单位 | 需要在 core/title/TTS 三层扩数据契约，是 #99 剩余里结构改动最大的一块，单独成批 |
| 第 4 波 | S4 复杂机会反应 | 依赖 `reaction_flow` 与推进/投入收据统一，先做“多步/多反应源/打断撤销”模型，再逐入口接入 |
| 第 5 波 | S5 特殊阵型与失序/骑兵目标 | 先逐条核规则原文再决定允许矩阵，避免把禁止场景错误放开 |
| 第 6 波 | S6 组结果撤退与推进边界 | 多数属于收尾边界，按实际可触发性优先级逐项收口 |
| 持续 | S7 实机验收 | 规则代码完成后配合 #100/#101，不能用合成测试代替 |

每个切片建议独立提交；提交前先 `git fetch` 确认 #97/#98 改动是否碰到同一函数，避免并行覆盖。

## 四、各切片详细方案

### S1 攻守双边混合战果与组外活敌

**规则依据**

- 16.1.1 步骤 5d：所有突击与防御堆叠都必须参与且仅参与一次近战；结果同时应用，突击堆叠先于防御堆叠执行溃退或畏缩。
- 16.2.7：独立近战组分别掷骰、所有结果同时生效。
- 16.7：畏缩/溃退与离开敌方影响区的损失。
- 16.9：目标格腾空后的实际推进与冲力。
- 9.0/10.1/12.11.1/12.12.3：good 普通步兵按正面几何投影影响区；失序普通步兵六面投影；PGD 单位不投影影响区。

**当前缺口**

1. `vacancySurvivorsAttackerLoss(melee)` 只接受 `blank + AS/AR/AD`；`vacancySurvivorsDefenderLoss` 只接受 `blank + DS/DR/DD`，并且 `groupedFireVacancy` 用 `if losses ... elseif wins` 互斥处理。真实混合结果如 `AD2 + DS`、`AR + blank + DD2` 会落到 `group_fire_nonblank_pending`。
2. 组外仍有活敌时：
   - `vacancySurvivorsDefenderLoss` 要求 `ex.postExpected` 中所有存活战斗单位都在本次组结果的 `seen` 集合中；
   - `vacancyDefenderAdvanceZones` 对没有守方退移回执且不是 `good + assault_target` 的敌人直接返回 `partial vacancy enemy aftermath unverified`；
   - `vacancyRetreatZones` 只支持 `state=="good"` 的普通敌军，不能处理组外失序/PGD 敌人。

**实施要点**

1. 先把近战结果分类抽成单一函数，返回：
   - 是否存在攻方损失结果（`AS/AR/AD#`）；
   - 是否存在守方损失结果（`DS/DR/DD#`）；
   - 空白组集合；
   - 每个组是否属于本次 `liveGroups`、是否重复、组内单位是否完整；
   - 非空白结果是否全部属于合法两类，否则继续 fail closed。
2. 改写 `groupedFireVacancy` 的结果分支，不再以 `losses`/`wins` 互斥：
   - 若同时存在攻方损失与守方损失，分别校验 `group-results-attacker` 与 `group-results-defender` 两份回执；
   - 先落实攻方损失（AS 移除、AR/AD 退移与每格损失），再落实守方损失（DS 移除、DR/DD 退移与 PGD/混乱状态），与 16.1.1 5d 顺序一致；
   - 只有守方损失组进入 `winning` 推进；攻方损失组不得错误进入胜组推进；
   - 火力腾空组仍按原顺序在所有存活组结果之后推进。
3. 抽出统一的战后影响区入口（例如 `vacancyAftermathZones`），供 `presentGroupResults`、`presentFireVacancyAdvance`、`presentMultiAdvance` 共用：
   - 退移后的 DR/DD 单位按 12.11.1 投影六面；PGD 不投影；
   - 空白 good 守方按 `vacancyGoodEnemyZones` 的正面几何投影；
   - 组外活敌必须按实际状态/阵型投影，无法证明时仍返回明确阻断，不静默当作无影响区。
4. 检查 `presentGroupResults` 的 `choices` 生成：混合战果下攻击方与守方各自只生成自己损失组的选择，不允许把对方组塞进另一方的 `spec.choices`。

**回归验收**

- 四组夹具：`火力腾空组 + blank 组 + AD2/AR 组 + DS/DR 组`，走真实 `presentGroupPlan → MultiCheck → MultiFireRoll → MultiExchange → GroupResults(attacker) → GroupResults(defender) → 移除/推进 → Cleanup`。
- 断言攻方退移/移除先于守方退移；胜组推进顺序和火力腾空组推进顺序正确；`uz/ux` 等未损失单位不被错误加损失。
- 组外活敌四种状态分别测：good 正面且有影响区（应阻止推进/冲力停止）、disorder 六面、PGD 无影响区、非普通阵型/未验证地形（必须明确阻断而非误判）。
- 每步中间保存/读档、重复确认、撤销后重做；最终清旗完整。
- 原 `blank + 同侧损失` 两条回归继续通过。

### S2 特殊建筑多组完整链

**规则依据**

- 16.5.4：特殊建筑中的单位自动抵抗，但仍掷骰决定有效防御射击与防御偏移。
- 16.6.2：特殊建筑每格只有 6 个兵力点可参与攻击/防御；16.6.2.1 工兵顶部修正按原文另行核对。
- 16.7.1：特殊建筑中单位不因畏缩撤离，仍会混乱/溃退。
- 16.9.3.4：通用阵型地形不执行突击冲力。

**当前缺口**

1. `presentGroupPlan` 只允许主目标（`d.result.defender`）进入特殊建筑分支；特殊建筑中共格守方在 `joined special building defender requires dedicated resolver` 被拒。
2. `groupedFireVacancy` 对 `g.special_building` 直接返回 `nil`；特殊建筑组出现守方被火力腾空时没有终端路径。
3. `presentFireVacancyAdvance` 对 `d.result.special_building` 直接 `fire vacancy special formation resolver required`，即使该组本应无冲力结束。
4. 特殊建筑组与普通组混合时，`presentMultiAdvance` 的 `partialDefeat`/后续推进需要验证建筑规则与堆叠上限，不能把普通组逻辑直接套用。

**实施要点**

1. 扩展 `presentGroupPlan` 的建筑元数据与共格守方支持：
   - 每个组保存 `special_building=true`、`building_terrain`、守方完整堆叠顺序；
   - 仅当主站经过核对的建筑地形/标志与当前地图一致时放行，否则显式阻断；
   - 攻击方与防御方的参战点数上限 6 在 `presentMultiExchange`/`presentAssaultMelee` 均按组独立封顶，同时保留实际兵力用于伤亡结算。
2. 在 `groupedFireVacancy` 中解除对 `special_building` 的统一拒绝，但按组逐项验证：
   - 自动抵抗、防御射击倍数、6 点封顶、DD 原地混乱、DS 移除、无冲力；
   - 火力腾空建筑组推进到空建筑格时，按普通推进处理但跳过冲力（16.9.3.4），并验证建筑格容量/位移；
   - 共格守方被 DS/DD 处理时按顶层顺序分摊损失与退移。
3. `presentFireVacancyAdvance` 保留建筑推进的显式分支：建筑组只能验证过的地形进入，完成后 `no_momentum_reason="16.9.3.4"`，不允许以默认“无目标”跳过建筑检查。
4. 补齐 `presentMultiAdvance` 对特殊建筑组胜出后推进/位移的验证，建筑组不进入冲力表循环。

**回归验收**

- 真实 Church 夹具：两个攻击堆（含一个共格堆）对一个共格守方堆；自动抵抗但仍掷防御射击/偏移骰；6 点限制；DD 原地混乱不撤；DS 实体移除后两组按顺序推进/位移；无冲力。
- 火力腾空：一个建筑组守方被火力消灭 + 另一普通组存活/损失，建筑组推进到腾空格且无冲力。
- 非建筑地形伪装特殊建筑、未核地形、建筑堆叠超限、建筑内 DS 后目标格仍被占等负例必须明确失败。
- 保存恢复、撤销/重试、最终清旗。

### S3 多格单位突击（16.2.7.1 / 16.2.7.4）

**规则依据**

- 16.2.7.1：多格阵型步兵突击两个敌方堆叠时，必须以半近战值对每个格子近战；每格分别近战/修正；所有目标都被迫撤退后才允许推进，冲力只能跟进其中一个堆叠。
- 16.2.7.4：一个单位突击一个多格单位时，必须突击其正面所有格；多格单位的全部格合并计算接近/抵抗修正、火力（如适用）和近战值。
- 12.6.5/12.8 的多格横队、多格道路纵队数据模型已有 `cells` / `multi_hex` 基础，但突击侧尚未接入。

**当前缺口**

- `ordinary()` 明确排除 `multi_hex`；`combatUnit` 只带单 `hex`。
- `presentGroupPlan` 固定 `#ds==1` 且每组只有一个 defender 堆叠，不能表示多格单位多格目标或一个多格攻方同时打多个目标格。
- `presentGroupResults`、`presentMultiRetreat` 按单组单结果处理，不能合计多格攻方的多个近战结果后再统一适用退移/推进。
- core 层近战上下文没有“每格半值/目标格列表”的字段。

**实施要点**

拆成两个可独立验收的子切片，先易后难：

1. **S3a：单攻方突击多格目标（16.2.7.4）**
   - 新增多格单位规范化 helper：读取 `multi_hex`/`cells`、单位主格与正面边、所有正面相邻格；
   - 组计划把多格防御单位的所有正面格冻结为一个目标集合，接近/抵抗检定按整单位合并兵力掷一次，火力/近战合并；
   - 结果只产生一个组结果，但退移/损失/移除必须对该多格实体的所有格生效或按原文收拢；
   - 推进进入目标格时校验多格实体是否实际可进入/收拢，不能只移动主格。
2. **S3b：多格攻方突击两个目标（16.2.7.1）**
   - 组模型支持一个 `attacker` 多格实体关联多个 `defender` 目标堆叠；每组/目标格分别执行接近、抵抗、火力、近战；
   - 近战值按格分配半值，分别查表与计算侧背倍率；攻方损失合计后统一应用，不能在第一个目标后就提前退移/死亡；
   - 只有所有目标格都腾空才允许推进；多个目标同时腾空时冲力选择其中一个退路，其他退路不再跟进；
   - 收据保存 `cells`、每目标格结果、合计损失与实体新位置，保证存读档后不重算骰。

**回归验收**

- core `tests/core/assault_melee.lua` / `assault_combat.lua`：半值赔率、多格目标合并计算、分别修正；title `tests/titles/moscowa/assault.lua` 真实表查值。
- TTS `tests/tts/assault_flow.lua`：合成多格目标受击、存活/DS/退移；多格攻方打两个目标，其中一个 DD、一个 blank 的推进阻断；两个目标都腾空后的单路冲力。
- 真实多格单位状态来自图包 `cells`，不伪造多格数据；真实存档若数据不足记录在 S7，不用默认值补。

### S4 预备队与推进中的复杂机会反应

**规则依据**

- 16.8.3：预备队沿有效推进路径移动时，可能触发机会反应（机会射击、机会冲锋等），并可能被打断投入。
- 16.9.4：突击后推进/冲力可触发机会反应。
- 16.2.5.3：突击单位及其目标不得进行机会射击。
- 19.x：骑兵机会冲锋/反应冲锋的资格、方向与中断。

**当前缺口**

- `presentReserveCommit` 默认拒绝路径中任何机会反应，只支持“单步、空格、单个正面直线 ready line 轻骑且强度 >4、普通 Clear”的窄 `reserve_reaction` 窗口；多步路径、多个骑兵来源、非直线/侧背、机会射击都落入 pending。
- `presentFireVacancyAdvance` 只支持单来源机会射击；`opportunity_reactions` 直接 `fire vacancy opportunity reaction resolver pending`，多来源只支持单侧。
- `presentMultiAdvance` 对转向冲力+机会、两格骑兵、合并火力/共格骑兵、多侧反应、致死/士气中断仍有多个 separate resolver 阻断。

**实施要点**

1. 把“可被机会反应打断的移动步”抽象成统一收据接口，供 `presentReserveCommit`、`presentFireVacancyAdvance`、`presentMultiAdvance` 复用：
   - 每一步锁定 `from/to/mover/formation/state/side`；
   - 调用 `api.opportunity.check`，有反应时只建立 `assault_advance_proposal`/预备队专用 proposal，不提前 `consume`；
   - 反应链完成后统一生成“完成移动”或“取消移动”收据，并保留 proposal id 与 consumed receipts 链。
2. 预备队支持：
   - 多步路径每一步检查机会反应，支持逐步推进与被打断后保持原位/已投入部分；
   - 多个反应源按固定顺序（与反应优先序一致）逐个裁决，任一成功按对应机会冲锋/射击结果中断原投入；
   - 与 `reaction_flow` 的召回/失败/成功收据复用，避免复制一套规则。
3. 多组推进支持：
   - 多个反应源/多侧来源按固定顺序串行裁决；
   - 共格堆叠推进时，明确由哪个顶层/成员作为反应目标与损失承受者；
   - 推进被消灭/士气失败时记录取消或混乱收据，不吞掉已发生机会射击；
   - 转向冲力需要新的合法朝向时，先锁朝向再请求机会反应，避免用旧朝向计算影响区。
4. 每个切片优先放开已被现有测试夹具证明的普通阵型/普通地形组合；非普通、多格、特殊建筑继续显式阻断。

**回归验收**

- 两步预备队路径 + 单个骑兵机会冲锋（成功/失败/召回）；两个不同方向骑兵先后响应；机会射击致死/士气失败后的投入中断。
- 预备队被打断后原 `commit` 收据撤销/恢复，保存读档不重掷骰。
- 多组胜组推进：两个机会反应源、转向冲力+机会、共格堆叠骑兵反应、致死取消。
- 所有新路径断言 `consumed_receipts` 与 proposal `used` 链完整，最终可 cleanup 清旗。

### S5 特殊阵型、失序与骑兵目标边界

**规则依据**

- 16.3 突击前撤退；16.4.3 阵型变换失败混乱；16.5 抵抗失败混乱；16.2.8 步兵突击骑兵：骑兵自动抵抗、无防御射击、成功后无冲力，但可机会/反应冲锋或移动。
- 12.9 方阵、12.10 散兵、通用阵型地形与特殊建筑的交互，需逐条核原文后再定允许矩阵，不能在计划里预设“全部允许”。

**当前缺口**

- `ordinary()` 只接受步兵 `line/column`（特殊建筑下 `general`），排除 `multi_hex`、方阵、散兵及其他阵型。
- `presentGroupPlan` 强制所有参与者 `state=="good"`，无法表达混乱单位参加多组突击；`presentCheck` 单组 `disordered approach or resistance requires retreat resolver`。
- `presentMultiExchange` 已有“二轮检定后组内失序”的半火力通用防御行支持，但特殊地形/特殊阵型/多格组合仍会落到 `multi-round special terrain or disorder requires resolver`。
- 没有 16.2.8 的骑兵目标组进入路径（当前 `ordinary` 不接纳骑兵）。

**实施要点**

1. 先做一张“角色 × 兵种 × 阵型 × 地形 × 状态”允许矩阵，逐条写规则依据；只对矩阵中有原文依据的组合实现。
2. 优先补：
   - 二轮检定失败导致的组内失序、组内失序单位继续履行后续火力/近战/结果（已有部分，补齐边界与存读）；
   - 单组/多组与特殊建筑、`general` 阵型的正确防御射值/近战值；
   - 16.2.8 骑兵目标：自动抵抗、无防御射击、无冲力、机会/反应冲锋保留。
3. 其它方阵/散兵/多格混合继续 fail closed，并给出条号化原因，不静默当普通步兵处理。

**回归验收**

- 每个放开的组合一条真实入口回归，含检定失败失序后的火力减半、防御行、近战赔率、结果退移。
- 每个禁止组合一条负例，断言返回明确原因且不产生半成品 patch。
- 骑兵目标组：自动抵抗仍可掷防御偏移、无防御射击、无冲力；不回归 #97 大冲锋测试。

### S6 组结果撤退与推进边界

**规则依据**

- 16.7 / 16.7.1–16.7.4：畏缩、溃退、每离开影响区一次损失、非自愿移动不触发机会反应。
- 16.9.2 / 16.9.3：多堆推进超限位移回原格、沿退路冲力、堆叠违规停止。
- 11.1.5 / 13.2.4：位移顺序、撤退优先序；15.3/10.5 损失承担。

**当前缺口**

- `mixed movement allowance joined rout pending`：共格堆成员印刷移动力不一致时，溃退路径无法确定统一预算。
- `group special retreat requires dedicated resolver`：组结果退移出现 `p.removed`、损兵归零或剩余 MP 未耗尽等特殊路径时阻断。
- `group special cover route pending` / `multi-rout seeking cover requires dedicated resolver`：溃退寻找 15 格内掩护/地图标记未接入。
- `retreat occupied hex requires stack resolver`：撤退路径进入/穿过友军或其他堆叠时未支持合堆/位移。
- `displacement origin occupied; dedicated resolver pending`：16.9.2 多堆推进超限时，回退原格已被其他堆叠占用。

**实施要点**

1. 先核对“共格溃退使用谁的行动力”原文；若原文只允许统一移动力，则保持显式阻断并在 issue 说明；若允许顶层/统一规则，则实现统一 allowance 并记录顶层损失一次。
2. 接入 `map` 的掩护/地形标记查询，补齐溃退寻找掩护；数据缺失（地图未标）时返回明确缺数据，不猜地形。
3. 撤退占格支持按 `stack_order` 合堆/位移，若跨地形/阵型不兼容则显式失败。
4. 16.9.2 位移回原格被占时，按先入先出/超限顺序计算位移链，每个位移生成独立 receipt，禁止覆盖原占格单位。

**回归验收**

- 混速共格堆、溃退进友军格、寻找掩护成功/失败、位移回原格被占的两堆冲突，各自有真实入口回归与存读档。
- 所有失败分支断言原盘面位置/状态/回执未被部分写入。

## 五、测试与提交节奏

每个切片固定执行：

1. 读对应规则原文与现有测试，先补一条当前必失败的回归（确认失败原因就是目标缺口）。
2. 最小实现，不同时改无关 pending 分支。
3. 运行定向回归：
   - `tests/tts/assault_flow.lua`
   - 涉及的 `tests/core/assault*.lua`、`tests/titles/moscowa/assault.lua`
4. 运行全量门禁：
   - `python -m unittest discover -s tests -p "test_*.py"`
   - `python tools/build.py --title moscowa`
   - `lua tests/run.lua`
5. 自查并要求 review：完整 diff、存读档、重复确认、撤销/重试、失败不写半成品、TTS 文件中不出现作品名/`titles/`。
6. 经用户明确说“推送”后才提交/推送；issue 评论与关闭也等用户明确指示。#99 关闭前在 issue 追加一份完成矩阵，列出已实现、规则不允许、留待 #100/#101 的项。

## 六、明确不做

- 不在 #99 里顺手做 `docs/后续任务方案.md` 的 C 类三项（12.8.4 突击/冲锋禁令、`defenseSides` 受击面消费、反应/临机冲锋半回旋），它们排在 #97–#99 合并之后。
- 不跑 `ai-selfplay` 回归。
- 不用合成 fixture 冒充真实 TTS 存读档、真实多格实体或真实算子垂直顶底顺序；这些归 S7 / #100 / #101。
- 数据缺失不补默认值、不猜规则；无法证明的阵型/地形/影响区继续显式阻断。