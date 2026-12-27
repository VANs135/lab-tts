# 完成矩阵 · v0.9.0-alpha

下表区分程序实现和实机验收。关联开发任务均已关闭，整体验收仍由 [#101](https://github.com/VANs135/lab-tts/issues/101) 跟踪。测试步骤见 [A01–A12](Alpha验收与发布计划.md)，状态见[验收记录](验收记录.md)。

| 范围 | 可复查的实现或证据 | 待实测与边界 |
|---|---|---|
| #97 大冲锋 | [联调流程](大冲锋联调.md)与骑兵回归 | A08、A10，含多单位顺序与中断 |
| #98 两攻一守 | [分组战果与推进](两攻一守联调.md) | A09、A10，核对实体撤退和推进 |
| #99 多组突击与机会反应 | 本文历史矩阵，含 385b8fe 的两格轻骑反应与冲力修正 | A06、A09、A10。特殊建筑守方堆溃退、多侧机会来源等见下文第四节 |
| 登记与落子 | [堆顶吸附](算子吸附与堆叠.md)、图外预备队距离检查、初设核对工具 | A02、A03 部分实测，多人操作待测 |
| 存档与撤销 | [保存性能](回退检查点性能.md)与单人初设读回 | A11、A12，未验证长局、双方重连和宿主双载荷 |

## Issue #99 分支交付记录（历史）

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

## 〇之二、旧任务 #69/#71 核查补缺（2026-12-27 后续轮）

- 核查结论：**#71（S6 组结果撤退与推进边界）有真缺**，本轮补了三项；**#69（S4 复杂机会反应）部分补齐**——本次续轮补了预备队双步路径（首步触发）与多骑顺序窗口（见 〇之三），并补了单目标推进、火力腾空及分组合射火力腾空的两格直线轻骑机会反应（见 〇之四）；多侧机会来源、预备队仅后续步/机会射击/邻敌/特殊地形及全形状深度2机会区仍未建，维持显式阻断与 §四 #4 记录，不静默放开。
1. **13.1.3.1 共格堆叠移动力取整堆最低**：规则原文“一个堆叠的移动力为堆叠中任何单位的最低移动力”。`presentGroupResults` 的 AR 溃退 allowance 由只看堆顶印刷 MP 改为遍历整堆成员校验 `printed_movement/printed_mp` 并取最小值（`verified.stack_printed_mp` 记录该值）；不再阻断 `mixed movement allowance joined rout pending`。
2. **13.2.6 到达 15 格后的寻掩蔽续行**：新增顶层 `routStaysBeyond15(path,enemies,distance)`。单目标 `presentResult`、组结果 `presentGroupResults`、多堆 `presentMultiRetreat` 的溃退：`ended=="distance_15"|"cover_reached"` 沿用原判定；对“玩家选择路径跨过 15 格后耗尽 MP（`ended=="mp_exhausted"`，但之后每一格距所有敌军仍 ≥15）”由 `routStaysBeyond15` 接受并记 `verified.cover_seek=true`；若路径跨过 15 格后又折回 <15 格或敌距不可算，仍显式失败（`group special cover route pending` / `rout seeking cover unresolved` / `multi-rout seeking cover requires dedicated resolver`）。选择列表可含未实际走到的末尾计划格（`reached15 or beyond15` 时允许）。
   - 回归：`tests/tts/assault_flow.lua` 的 `joined-group-cover-seeking-mp-exhausted`（顶 12 / 底 10 印刷 MP 共格堆：`allowance==15`、`stack_printed_mp==10`、`ended=="mp_exhausted"`、`total_cost==15`、`final_distance>=15`、`cover_seek==true`；同组独立堆满 MP 溃退仍 `mp_exhausted` 且 `cover_seek==nil`，确认→守方空结果→清理）。
3. **13.2.4 / 13.2.7 / 10.5 组结果与多堆撤退消灭**：无合法撤退格投降移出（`ended=="surrendered"`、`no_legal_retreat_hex`）、畏缩/溃退出图（`off_map`）、离 ZOI 损失达到堆叠兵力（`retreat_loss`）不再阻断 `group special retreat requires dedicated resolver` / `multi-retreat special removal required`：结果写 `eliminated_guids[guid]=原因` 与 `{guid,strength=0,removed=true,in_assault|assault_target=false}` patch；实体算子须先在盘外才写回（`checkElimination` zero_on_apply），写回后 `removed=true`、`positions=nil`。`declaration()`/`M.status`（组结果与 multi_retreat 分支）/`presentCleanup` 认可 `eliminated_guids` 的已移除成员（与投降的 `eliminate-<guid>` 收据区分，不要求额外移除收据）。
   - 回归：`joined-group-retreat-no-legal-hex`（共格攻堆无合法退路：`eliminated_guids`=`no_legal_retreat_hex`、`ended=="surrendered"`、`removed==true`；同组另一独立堆同骰正常 AD2 畏缩损 1 混乱存活；未移出盘外时写回失败，移出后重试写回成功、清理完成）；`multi-stack-flinch-off-map`（三堆 AD2 均在 `island` 小地图走出地图：三枚 `eliminated_guids=="off_map"`、`removed==true`、重复收据、清理完成）。
   - 仍未补（保持阻断，归后续 S6）：退路占格（`retreat occupied hex requires stack resolver` / `group retreat occupied hex`）、位移原格被占（`displacement origin occupied`）、推进合堆/异阵型（`mixed advancing joined formation requires dedicated resolver`、`advance destination stack ...`）等 §四 #8。火力腾空并存组的存活组若撤退消灭，也在 `presentGroupResults` 以 `group fire vacancy retreat elimination requires dedicated resolver` 显式阻断，不落收据（review 修复：避免 `group-results-*` 确认后 `groupedFireVacancy` 校验卡死）。
   - review 修复：`core/an_xxx/rules/assault_results.lua` 的 10.5 离 ZOI 损失在 `applyLosses` 前按堆叠现存兵力封顶（超过时按整堆打空，不再让损失分配器报 `incomplete`），组结果与多堆的 `retreat_loss>=兵力` 撤退消灭因此完整可用；`presentGroupResults` 在成员被撤退损失清零时同步从 `routed_guids` 剔除该成员。

## 〇之三、S4 预备队双步路径与多骑顺序机会反应（2026-12-27 续）

- 规则：16.8.3（投入路径逐格合法、半 MP、机会反应可打断投入）、19.18.1（每堆骑兵每触发事件一次、多支按序直至一支成功）、19.18.2/19.18.3（两格正面机会区、成功即接敌中断原投入）。
1. **双步预备队路径**：`presentReserveCommit` 现允许 `path` 两步且空格终点；骑兵机会窗口仍锁定“离开原格的第一步”（移动发生前），拒绝放弃/士气失败后按原两步路径实际投入至最终格。若骑兵机会区只覆盖第二步（首步不在区）则仍以 `reserve later-step cavalry opportunity requires dedicated resolver` 显式阻断，不静默跳过，也不把该骑兵挪到首步裁决。
2. **多骑顺序窗口**：同一触发点可由多名合格正面直线轻骑依次响应；`pendingReserveReaction` 取最高 `window_index` 的未提交窗口，前一窗放弃/失败后 `presentReserveCommit` 产出下一窗（`<id>-reserve-proposal-window-N-proposal`）并重新要求行动方确认，所有窗口共享同一冻结棋盘/投入快照；任一后续窗成功冲锋仍按 19.18.3 进入真实战斗并在完成后中断原投入；全部放弃/失败才落入真实投入。支持可选 `reaction_order` 显式排序（须覆盖全部候选人），缺省按 guid 稳定排序；保存/读档保留窗口序列，旧单窗收据缺 `candidates/window_index` 时按单骑兼容回退。
3. **回归（`tests/tts/assault_flow.lua`）**：`actual-reserve-opportunity-twostep`（两步路径窗→放弃→真实两步投入至 `mixedContact`、撤销/重做/存读档重复）、`actual-reserve-opportunity-multi`（双骑：首骑放弃→第二窗→第二骑放弃→真实投入；以及第二骑成功机会冲锋在落子前中断原投入并进入 `reserve_reaction_contact_pending`）、`actual-reserve-opportunity-laterstep`（仅覆盖第二步的骑兵显式阻断且无收据/无位移）。
4. **仍未放开（维持显式阻断）**：预备队 `opportunity_fire` / 起始邻敌影响区 / 非普通地形或阵型 / 非直线骑兵；多侧机会来源与多组共格骑兵接触；相关字符串仍归 §四 #4。（单目标推进、普通/分组合射火力腾空两格直线轻骑机会反应已由 〇之四 接入，见下。）

## 〇之四、S4 单目标推进与火力腾空两格轻骑机会反应（2026-12-27 本轮）

- 规则：10.1.3.2、15.6、16.2.5.3、16.9（推进前先将单位标记 disorder）、19.18.1–19.18.5（两格正面机会区；每堆骑兵每触发事件一次、可先机会射击再机会冲锋；机会冲锋成功接敌即中断原推进并锁定未用 MP）。
1. **两格直线轻骑触发**：`advanceTwoHexContacts(api,panel,expected,from,moverSide,map)` 从真实盘面扫描符合 19.18.2 窄切片的骑兵（敌对、cavalry、good/line/ready、strength>4、未 charge_active/contact/flipped、facing 两方向中有一向与推进方向相反），取 `mid=neighbor(u.hex,dir)`、`neighbor(mid,dir)==from`，要求绑定有效、mid 空、mid 与目标 Clear 且无坡/河/溪；返回 `{guid,side,mid,zone={unit={id=guid},side=...,arm="cavalry",hex=from}}`。该合成机会区仅用于让核心 `opportunity.check` 进入机会解析，不改写 `spec.zones`/真实 ZOI 表。
2. **既有提案保活与快照一致**：`appendExistingProposalZones(panel,baseKey,from,addZone)` 从根 `assault_advance_proposal` 与 `-window-N-proposal` 收据的 `result.opportunity.reaction_sources` 重建合成区并追加到每段推进的 `opZones`；机会冲锋战斗完成/骑兵移出盘面后，再次进入 `presentAssaultAdvance` 仍能让核心进入机会链读取已完成的 AS/DS/AR/AD/Bounce/DefenderPGD 中断证明并落中断收据。`advanceOpportunityWindows` 在 `approaches[src.guid]==nil` 时从同一 root 既有提案收据回填 `rider_to`，修复战斗后重算窗口与旧提案 `active_rider/rider_to` 冲突的 `advance opportunity proposal conflict`。
3. **火力腾空与分组合射接入**：`presentFireVacancyAdvance` 在 `api.opportunity.check` 前同样追加两格合成区与保活区（`fireZones` 保留 16.2.5.3 对 assault/assault_target 的排除）；`groupedFireVacancy` 识别火力腾空取消收据的 `result.progress.cancelled=="opportunity_charge"`（`pendingGroupAdvanceReaction` 对已完成机会冲锋折叠棋盘，交由 `presentFireVacancyAdvance` 写正式收据），并以存定的 `result.interruption` proof 与 `consumed_receipts` 校验取消链，不再要求既已 `used` 的提案重新通过未消费检查。`terminalOrdinaryFire` 与 `groupedFireVacancy` 的棋盘快照比较改用 `sameState`，避免骑兵结算留下显式 `charge_targeted=false` 被当成棋盘变化；`vacancyEnemyInfluenceState` 接受普通/混乱存活骑兵与炮兵（line/column），`vacancyGoodEnemyZones`/`vacancyOrdinaryInfluenceZones` 按 `u.arm or u.kind` 生成影响区，使骑兵机会源进入冲锋窗而非被当作未支持影响区。
4. **中断收尾**：单目标 `presentAdvance` 机会冲锋中断终局收据写单一 patch：攻击者存活时 `remaining_mp=0`，非 disorder 时补 `state="disorder"`（16.9）；普通/分组火力腾空取消收据锁 `remaining_mp=0` 并保持攻击者原状态（火力腾空推进不触发 16.9 混乱），攻击者仍在原格、骑兵已被移除，清理按既有链完成。
   - **review 修复（AS/DS/DR(PGD) 全结果收口）**：机会冲锋 DS 时推进方已被物理移除，DR（DefenderPGD）时推进方已移位并 PGD；`verifiedPendingInterruption`、`pendingGroupAdvanceReaction`、`groupedFireVacancy` 取消链、`terminalOrdinaryFire` 与 `M.status` 均按 `proof.mover_state` 与当前棋盘 `sameState` 校验中断结果，不再要求推进方留在原位；`presentAdvance`/`presentFireVacancyAdvance` 对已完成的 `assault_advance`/`assault_fire_vacancy_advance` 取消收据直接收尾并写 `cancelled=true`/`interruption` 收据，取消收据链识别 `cancelled="opportunity_charge"`（含 `result.cancelled=true + progress.cancelled` 形态）。
   - **review 修复（分段冲力）**：`presentAdvance` 在构造 `defender` 后保存 `defenderBase` 基线，`stageBefore` 重放未提交冲力损失时复制基线而非已随核心 `applyLosses` 原地扣减的 `defender`，避免同一分段分段路径重复扣守军兵力；`M.status` 的 `latestPath` 与 staged 路径续跑按 `assault_advance_path` 收据 `request.id/(request.round or 1)` 查找（修复无 `round` 单轮推进不续跑的问题）。
5. **回归（`tests/tts/assault_flow.lua`）**：
   - `single-advance-opportunity-decline`：相邻轻骑机会反应提案→放弃→恢复单目标推进与动量。
   - `single-advance-opportunity-charge-as`：两格直线轻骑、`zones={}` → 提案→真实机会冲锋 AS 战斗→`Elimination`/`Finish` → 再次 `presentAssaultAdvance` 返回 `interrupted`；确认后攻击者留在原格、`state=disorder`、`remaining_mp=0`、骑兵已移除、清理完成。
   - `single-advance-opportunity-charge-ds` / `single-advance-opportunity-charge-dr`：机会冲锋 DS 后推进方投降移除、DR 后推进方 PGD 移位，中断收据、清理与存读档均完成。
   - `ordinary-fire-vacancy-opportunity-charge` / `ordinary-fire-vacancy-opportunity-charge-ds`：普通火力腾空推进，机会冲锋 AS/DS 后 `presentAssaultAdvance` 返回 `cancelled` + `interruption`；AS 时攻击者留在原格、保持 `good`、MP 0，DS 时攻击者已移除，清理完成。
   - `partial grouped defender fire vacancy opportunity charge AS/DS ...`：分组合射火力腾空，机会冲锋 AS 取消推进并锁 MP；DS 时推进组员移除，清理完成。
   - `staged-momentum-no-double-loss`：两格冲力第二格进入两格轻骑机会区，分段路 `defender_strength` 与盘面守军均只扣本次一格损失，续跑后总扣两格（验证不重复扣兵与 staged 续跑）。
6. **仍未放开（保持显式阻断）**：多侧机会来源（`advance multi-side opportunity requires resolver` / `fire vacancy multi-side opportunity requires resolver`）；多组共格骑兵接触；预备队仅后续步机会区、机会射击、起始邻敌、非普通地形/非直线骑兵；两格机会区只支持正面直线两格、Path Clear 且无坡/河/溪、中间空，未建 19.18.2 横队侧翼深度 2/斜向延伸等完整形状；`presentMultiAdvance` 仍走既有窄切片（`multi-side advance opportunity requires resolver`）。相关字符串归 §四 #4，不静默放开。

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
| S4 预备队与推进复杂机会反应 | **部分完成，复杂项显式阻断（2026-12-27 续轮补预备队双步首步/多骑顺序窗口，见 〇之三；本轮补单目标推进与火力腾空两格轻骑机会反应，见 〇之四）** | 单步预备队七类结果、召回、原投入中断既有回归；续轮补：两步预备队路径（首步触发）`actual-reserve-opportunity-twostep`、多骑顺序窗口与后续骑成功中断 `actual-reserve-opportunity-multi`、仅第二步骑兵显式拒绝 `actual-reserve-opportunity-laterstep`；本轮补：`single-advance-opportunity-decline`、`single-advance-opportunity-charge-as`、`ordinary-fire-vacancy-opportunity-charge`、分组合射 `partial grouped defender fire vacancy opportunity charge AS cancels advance and locks MP`。 | 多侧机会来源、多组共格骑兵接触、仅第二步预备队机会区、预备队机会射击/邻敌/非普通地形/非直线骑兵，以及 19.18.2 横队侧翼深度 2/斜向延伸等完整机会区形状仍显式阻断（§四 #4）；不静默放开。 |
| S5 特殊阵型、失序、骑兵目标 | **窄形已实现（16.2.8 骑兵目标）** | 普通步兵 line/column、特殊建筑 general、二轮检定失序后的部分组内火力已有回归；本轮按 16.2.8/16.5.2/19.14.7/16.9.3.5 落地**普通单堆步兵突击单算子骑兵目标**：`cavalryTarget()`（骑兵 line/column、营/团级、单格未移除、1–9 点且 `points==strength`、good/disorder、有士气；声明仍要求 good）、`M.declare` 写入 `cavalry_target`、自动抵抗（失败不混乱不给偏移，通过仍掷防御偏移骰）、守方无防御射击资格（`presentFireRoll` 拒绝 `fire=true`）、`combatUnit` 骑兵分支（`readiness/printed_movement/lance/cavalry_class`，`resisted_in_place=true` 使近战×0.5）、`presentExchange` 用 `cavalry|line/column` 防御行且把守方从防御射击查表剔除、`presentAdvance`/`presentFireVacancyAdvance` 无冲力（`no_momentum_reason="16.9.3.5"`，拒绝 momentum_die）。回归：`cavalry-target-1628`（含负例 general 阵型、>9 点拒绝；自动抵抗失败例 `cavalry-target-1628-auto`；全程声明→接近→抵抗→火力→近战→结果→推进→清理）。 | 方阵/散兵/多格混合骑兵等需按 12.9/12.10 原文逐条建立允许矩阵；资料未校读，继续 fail closed（`multi-round special terrain or disorder requires resolver`、`fire vacancy special formation resolver required` 等）。 |
| S6 组结果撤退/推进边界 | **部分完成，边界项显式阻断（2026-12-27 后续轮已补三项，见 〇之二）** | 普通地形组结果退移、占格/位移原格已覆盖的既有回归保留。13.2.6 已接 `stop_at_distance=15`、`retreatIsCover`、`cover_ok`（`reached15` 停格记 `cover_reached`）；后续轮补：13.1.3.1 共格堆叠取整堆最低印刷 MP（`stack_printed_mp`）、13.2.6 跨 15 后耗尽 MP 但仍全程 ≥15 的寻掩蔽续行（`routStaysBeyond15`、`cover_seek=true`）、13.2.4/13.2.7/10.5 组结果/多堆撤退消灭（`eliminated_guids` + `removed=true` patch，含状态/清理/写回校验）。回归：`joined-attacker-rout-distance-15`、`multi-attacker-rout-distance-15`、`joined-group-cover-seeking-mp-exhausted`、`joined-group-retreat-no-legal-hex`、`multi-stack-flinch-off-map`。 | 退路占格（`retreat occupied hex requires stack resolver` / `group retreat occupied hex`）、位移原格被占（`displacement origin occupied`）、推进合堆/异阵型等仍显式阻断（§四 #8）；`group special retreat requires dedicated resolver` / `multi-retreat special removal required` 仅剩非消灭的畏缩步数/MP 不匹配兜底。 |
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
| 4 | 预备队/火力腾空/多组推进的复杂机会反应（多步、多来源、转向、多侧、共格骑兵） | 16.8.3、16.9.4、19.x、16.2.5.3 | `reserve later-step cavalry opportunity requires dedicated resolver`、`reserve opportunity reaction pending`、`reserve complex cavalry opportunity pending`、`reserve non-straight cavalry opportunity pending`、`reserve path forbidden or special terrain requires dedicated resolver`、`reserve start adjacent enemy requires influence resolver`、`fire vacancy opportunity reaction resolver pending`、`fire vacancy multi-side opportunity requires resolver`、`fire vacancy special formation resolver required`、`multi-side advance opportunity requires resolver`、`assault advance opportunity resolution pending`（及 `fire vacancy opportunity changed mover...`、`cavalry contact interrupts advance...`） | **续轮已补**：两步预备队首步触发、多骑按序窗口/后续成功中断、旧单窗兼容（见 〇之三）；单目标推进、普通/分组合射火力腾空的两格直线轻骑机会反应（拒绝与机会冲锋 AS 中断、16.9 状态/MP 锁、取消收据链与清理，见 〇之四）。**仍为复杂模型未建**：仅覆盖后续步的预备队骑兵、预备队机会射击/邻敌/特殊地形/非直线骑兵、多侧机会来源、多组共格骑兵接触、`presentMultiAdvance` 多侧推进，以及 19.18.2 横队侧翼深度 2/斜向延伸等完整机会区形状；统一“可被打断的移动步”收据接口尚未覆盖多堆推进路径（旧任务 #69 剩余项，显式阻断）。 |
| 5 | 方阵/散兵/多格混骑等未核特殊阵型、特殊地形+失序组合 | 12.9、12.10、12.11、16.4.3、16.5.2 | `multi-round special terrain or disorder requires resolver`、`multi-round special fire state pending`、`disordered stack check pending`、`disordered approach or resistance requires retreat resolver`、`cavalry contact interrupts advance; actual combat resolution pending` | 资料未校读：需先按 12.9/12.10 原文建“角色×兵种×阵型×地形×状态”允许矩阵，未核前不当作普通步兵处理（S5）。 |
| 6 | 混速共格溃退（共格堆印刷移动力不一致） | 13.2、11.1.5、13.1.3.1 | ~~`mixed movement allowance joined rout pending`~~（后续轮已补：按整堆最低印刷移动力算溃退 allowance，见 〇之二 1） | 已解决：13.1.3.1 原文“堆叠移动力取任何单位最低值”；回归 `joined-group-cover-seeking-mp-exhausted`（顶 12 / 底 10 → `allowance==15`、`stack_printed_mp==10`）。 |
| 7 | 组/多堆溃退的特殊路径（损兵归零/移除、特殊退移） | 16.7.4、13.2.4、13.2.7、13.2.6、10.5、16.9.2 | `group special retreat requires dedicated resolver`、`multi-retreat special removal required`、`other multi-round result requires dedicated resolver`、`group special result pending`、`other assault result requires dedicated resolver` | **后续轮已补**：13.2.4 无合法格移除、13.2.7 出图消灭、10.5 损失达兵力（`eliminated_guids` + `removed=true` patch），13.2.6 跨 15 寻掩蔽（`routStaysBeyond15`、`cover_seek=true`），回归 `joined-group-retreat-no-legal-hex`、`multi-stack-flinch-off-map`、`joined-group-cover-seeking-mp-exhausted`；`group special retreat requires dedicated resolver` / `multi-retreat special removal required` 仅剩非消灭路径的兜底；`other ...` 为未接回调的防御性兜底。 |
| 8 | 退路占格 / 位移原格被占 / 加入未核堆叠 | 11.1.5、16.9.2、13.2.4 | `retreat occupied hex requires stack resolver`、`group retreat occupied hex`、`displacement origin occupied; dedicated resolver pending`、`interrupted joined-stack reaction requires shared stack resolver`、`PGD occupied hex requires stack resolver`、`occupied fire vacancy advance requires stack resolver`、`advance destination stack ... pending`、`mixed advancing joined formation requires dedicated resolver`、`interrupted special PGD removal/cover requires dedicated resolver`、`interrupted PGD cover route pending` | 复杂模型未建：撤退进友军堆/位移链/推进合堆需按堆叠顺序独立收据，方案 §S6-3/4。 |
| 9 | 推进后接触/消灭/投降后的自由冲力 | 16.9.2/16.9.3、16.9.3.5 | `momentum contact or elimination requires dedicated resolver`、`free direction momentum after surrender requires dedicated resolver`、`multi-advance edge or facing pending`、`advance requiring facing change needs resolver` | 复杂模型未建：普通单路冲力已通；接触新敌、消灭后改向、转向冲力未建。（`post assault advance not pending` 是 `presentAdvance` 的非目标轮次/非单目标/非 `post_advance` 阶段前置校验，属输入顺序门，不是缺口，不列入本表。） |
| 10 | 单目标路径的其它特殊分支（多轮非空白全堆移动、特殊阵型参与组、火力腾空后非空白残余结果） | 16.2.7、12.9/12.10 | `multi-round nonblank needs all-stack movement resolver`、`assault contact changed; special resolver required`、`group fire vacancy nonblank survivor result requires resolver`、`group fire vacancy other enemy influence requires resolver` | 复杂模型未建 / 资料未校读：仅覆盖已回归的组合，其余不静默。 |
| 11 | 真实多格实体、图包垂直顶底顺序、真实 TTS 存档 | — | — | 归 #100 / #101：本 issue 只用合成 fixture 回归，不冒充实机验收。 |

以上 1–10 项均为“请求进入该组合就会得到明确原因 + 不产生任何盘面/收据写入”的显式阻断，不存在未说明的 pending 分支。

## 五、门禁结果（2026-12-27 本轮实跑）

- `python tools/build.py --title moscowa`：成功，输出 `dist/moscowa/Global.lua`（改 `tts/` / `core/` 后先重建再跑回归）。
- 语法 `tts/assault_flow.lua`、`tests/tts/assault_flow.lua`：均 `SYNTAX_OK`。
- 定向 `tests/tts/assault_flow.lua`：全 PASS（含 `actual-reserve-opportunity-twostep`、`actual-reserve-opportunity-multi`、`actual-reserve-opportunity-laterstep`、`single-advance-opportunity-decline`、`single-advance-opportunity-charge-as`、`ordinary-fire-vacancy-opportunity-charge`、`partial grouped defender fire vacancy opportunity charge AS cancels advance and locks MP` 及既有机动/火力腾空/组结果/多堆回归），末行 `ONE_OK`；`tests/core/assault_results.lua` PASS（`T13`），末行 `ONE_OK`。
- Python 单测 `python -m unittest discover -s tests -p "test_*.py"`：`Ran 32 tests`，`OK (skipped=1)`。
- 全量 `python E:\Temp\runlua.py tests/run.lua`：全部 PASS，输出含 `LUA_RUN_OK`（退出码 0）。
- 本轮改动范围：`tts/assault_flow.lua`（两格直线轻骑机会区合成与既有提案保活、推进/火力腾空/分组合射机会链、机会冲锋中断 16.9 状态与 MP 锁、分组火力腾空取消收据校验与影响区 arm/状态放宽；另含前几轮预备队双步首步触发、多骑顺序窗口与 `tts/cavalry_flow.lua`/`tts/reaction_flow.lua` 提案泛化改动）、`tests/tts/assault_flow.lua`（新增 3 个夹具变体与 7 条 S4 相关回归）、本矩阵；未触及其他作品，未运行 `ai-selfplay`。改动未提交、未推送。

## 六、收口判定

核心三条主链（多组同时结算、攻守混合结果、特殊建筑多组、单攻方多格守方、清理与存读档）以及 S4 单目标/普通与分组合射火力腾空两格轻骑机会反应已有真实入口回归；所有未完成边界均为显式 fail closed 且原因记录在本矩阵、方案与 issue 评论中，不存在静默误算或半成品落盘。按 `docs/issue99后续方案.md` §1.2，本矩阵随 issue 评论附上后即可把 #99 置为 Done；剩余 1–10 项属后续切片（旧任务 #69/#71 中仍未建的组合）与 #100/#101。
