# 模块接口 v1

每个 Lua 文件返回模块表或构造函数，不在加载时操作桌面。Python 构建器只负责绑定。现有示例从 tts/global.lua 暴露入口。

| 接口 | 输入 | 输出 |
|---|---|---|
| LAB.shiftRoll(tens, ones, steps) | 两个 1–6 的整数、整数步数 | raw 原骰、index 从 0 起的修正序号、value 有效修正骰。越界时 value 缺省，交具体表处理 |
| LAB.nightCavalry(unit) | 含 mp、melee 的印刷值 | 返回新表 mp、melee。作品策略可提供 mpDelta、numerator、denominator |
| LAB.resolveFire(input) | 火力、防御、整数列移、原始有序双骰、整数骰移、注入的表结构 | status、结果码、effects、计算 trace。缺失与空白、明确无损分开 |
| LAB.allocateCasualties(input) | 事件编号、伤亡原因、攻击信息、自上而下的堆叠、各单位当前与初始兵力、队级 | status、适用条款、逐单位损失与剩余兵力、士气触发与原因 |
| LAB.deriveCapabilities(unit) | 兵种、初始与当前兵力、印刷火力与近战（骑兵另有散兵与长矛） | status、重算后的火力/近战/散兵/长矛、是否被消灭 |
| LAB.moraleEvent(spec) / LAB.moraleAddReason(event, reason) / LAB.moraleResolve(event, input) | 事件编号与原因、逐单位修正来源、自上而下的堆叠、注入的有序双骰 | status、逐单位通过或失败、合并后的修正、自然 11 与精英例外、失败后的状态 |
| LAB.session.* | 行动编号、作答方、待恢复步骤；违规种类与差额；局面 | choice／missing／done 三态结果；违规覆盖记录；不设行动权／LOS／胜负门槛 |
| LAB.panel.render / LAB.panel.dispatch | session 的结果；模拟回调 `{name, value, side, answer?, reason?}` | TTS XML 面板与按钮表；分发到 session 并附上最新结果 |
| `LAB.opportunity.*` | 影响区投射、动作检查、射击（机会／防御）、方阵提醒、方阵结成表与重整方阵士气检定（见下节） | status、来源清单、有效火力与列移、扣弹与提示、方阵候选、查表与重整方阵检定结果 |
| `LAB.shooting.*` | 射击环节的算程与同时射击快照：射程、射击弧、火防、密度、火力值、合射（15.1–15.5、15.7），可选规则开关（见下节） | status、逐项 trace、待落实损失、环节结束的落实结果与士气交接登记 |

## 接入层（TTS）

`LAB.session` 与 `LAB.panel` 是纯 Lua 会话与面板构造，不直接调用 TTS 全局对象、不引用作品目录；真实回调适配在装配层。行动编号、作答方、待恢复步骤强制非空，业务结果只有 `choice`、`missing`、`done`。规则依据与逐项接口见 `tts/README.md`，最小验收见 `tests/tts/reactions.lua` 与 `tests/test_tts.py`，覆盖 T17、T18、T20。

## 影响区、机会反应与方阵（T08–T10）

`LAB.opportunity` 是纯函数集合，不读地图、不算 LOS、不依赖作品目录；加载时以注入的 `morale` 模块构造（`dofile(".../opportunity.lua")(morale)`，构建器自动注入）。相邻格由调用方传入；地形阻挡在 front 列表里以 `{hex = "...", allowed = false}` 标注。测试见 `tests/core/opportunity.lua`。

| 接口 | 输入 | 输出 |
|---|---|---|
| `opportunity.zones(spec)` | `id`、`kind`（步兵／骑兵／炮兵／将领／弹药车）、可选 `formation`、`state`（`good`／`disorder`／`pgd`，与 `morale.lua` 同词）、`artillery_state`、`has_ammo`、`front` 列表 | status=`ok`／`none`／`missing`／`invalid`、`zone`、`blocked`、原因。行军队列、严重混乱（`pgd`）、挂车炮兵、将领、弹药车、无弹药放列炮兵不投射（10.1）；`disorder` 仍投射；未知 `state` 返回 `invalid` |
| `opportunity.check(spec)` | `mover`、`action`（`enter`／`inside_mp`／`formation_change`／`facing_change`／`leave`／`retreat_leave`）、`from`、`to`、`zones`、`mp_paid`、`left`、`through_friendly` | 是否触发机会射击／机会反应、火力来源与反应来源清单、结算格 `at_hex`、所用阵型；撤退另算 `retreat_loss`。进入不触发；变阵按旧阵型、离开按原格；改朝向仅耗 MP 时触发；撤退离开不触发机会反应而按 10.5 每堆叠每格 1 点、多堆叠不叠加、穿友军抵消 |
| `opportunity.opportunityFire(spec)`／`defensiveFire(spec)`／`fire(spec)` | `attackers`（`unit`、`kind`、`base_firepower`、炮兵另需 `artillery_state`、`has_ammo`）、`adjacent` | 有效火力（机会射击合计后 ½，防御射击原值）、`effective_value`、`column_shift`（有放列炮兵参与且目标相邻时 +2，即 18.8.1 的右移两列）、`ammo_spent`／`ammo_consumed`（机会射击不扣，防御射击扣 1）、`used`、`blocked`、`prompts`（如 `artillery_no_ammo_supply`、`artillery_limbered`、`cavalry_has_no_firepower`） |
| `opportunity.squarePrompt(spec)` | `move`（`id`、`kind` 自愿／冲锋／非自愿、`charge_id`、`cavalry.side`；冲锋移动只需 `id`／`charge_id` 之一，按 `charge_id` 去重）、`infantry` 列表（`unit`、`side`、`kind`、`formation`、`strength`、`distance`、`state`（`disorder` 不得结方阵，19.3）、`los`、`limbered_artillery_stacked`）、可选 `attempts` | `prompt` 是否有提醒；`candidates`（模式 `square`／`reformed_square`、`needs_los`、`eligible`、`can_attempt`）与 `excluded`（逐项原因）。LOS 由玩家判定，`los` 未给时只提醒不自动计算；非自愿移动不提醒 |
| `opportunity.recordSquareAttempt(attempts, unitId, move)` | 尝试列表、单位、移动或冲锋（冲锋按 `charge_id` 去重） | 登记或 `duplicate = true` |
| `opportunity.squareTable(spec)` | `table`（`id`、`version`、`cells[nationality][distance] = { {kind, from, to}, ... }`，每项是方阵结成表 19.7.1 的一段骰点范围）、`nationality`、`distance`（1–4）、`dice`（合法有序双骰 11–66）、`dice_shift`（按表底修正，默认 0） | status=`result`／`missing`／`invalid`、`outcome`（`square`／`disorder`／`pgd`）、`formed`／`disordered`／`pgd`、命中的 `range`、修正骰点与依据条款（19.7.1）。同一国籍与距离按修正后骰点落入不同范围给不同结果。范围端点须为合法有序双骰且按六进制序号从低到高、不重叠；缺行、缺格、未命中范围显式报缺（`square_table_result_missing`）；修正后骰点超过 66 按方阵结成表表注钳为 66（`trace.dice_clamped = "above_66"`），低于 11 显式报缺 `dice_shift_out_of_range`。19.7.2 重整方阵不走本接口（`mode` 非 `square` 返回 `invalid / square_table_handles_19_7_1_only`） |
| `opportunity.reformedSquare(spec)` | `event_id`、`distance`（1–4，1 为邻格）、`dice`（11–66）、`stack`（同 `morale.resolve` 条目，可带 `road_column_hexes` 非负整数）、`table`（`id`、`version`、`road_column_per_hex`、`cells[distance] = {modifier, failure = "disorder"｜"pgd"}`）、可选 `cause` | 依 19.7.2：为该堆叠登记 19.7.2 距离修正与道路纵队「每部署格」修正，交 `morale.resolve` 做一次士气检定（20.1，含 20.1.1 链式 +3 与精英忽略负修正）。通过者 `outcome = "square"` 且 `collapse_to_one_hex = true`（占据多格合并至 1 格）；失败者按该距离的 `failure` 得 `disorder` 或 `pgd`。返回 `passed`／`failed`／`mixed`／`displace`（部分通过时失败者位移，11.1.5）、`outcomes`、`morale`。缺表、缺格、有道路纵队却缺 `road_column_per_hex` 显式报缺 |

## 火力查表输入

表对象使用 `id`、`version`、`columns` 和 `rows`。columns 是按比率严格递增的数组，每列含稳定 `id`、正数 `numerator` 与 `denominator`。rows 用修正后的有序双骰值（11–66）索引，再用列 ID 索引单元格。

单元格必须显式声明 kind：
- `{kind="result", code="...", effects=...}`
- `{kind="blank"}`：表内空白，返回 status=`blank`。
- `{kind="no_loss", code="...", losses=0}`：明确无损，返回 status=`no_loss`。

缺失的表、行、列或单元格返回 status=`missing` 和 reason，不得推断为零伤亡。列移在选出基础比率列后应用；骰移按有序双骰 36 格序号应用。trace 保留输入、选中列、修正骰点和表版本。

最小自造表验收见 `tests/core/fire.lua`，覆盖 T02、T13、T21。不得提交原始表卡或未经核准的表格数值。

## 伤亡与士气的输入

`LAB.allocateCasualties` 的 stack 按堆叠自上而下排列，只含战斗单位（步兵、骑兵、炮兵、弹药车）；将领与标记不承担损失，由调用方排除。炮兵必须给出 state（`deployed` 放列／`limbered` 挂车）。原因用固定词汇：`fire_combat`、`skirmish`、`offensive_fire`、`defensive_fire`、`melee`、`involuntary_move`；未列出的原因返回 status=`missing`。多单位堆叠的火力战还必须给出 attack.kind，炮兵攻击给出 attack.band（`short`／`medium`／`long`，18.7）。

损失按 17.1.1（顶部；目标格遭中程或长程炮兵射击且多点伤亡时自上而下尽可能平均）、17.1.1.1（放列炮兵与步兵同格：步兵奇数、炮兵偶数）、17.1.2（近战与穿越敌方影响区的非自愿移动归顶部）、18.10.5（近战中的炮兵承担全部损失）分配。缺少原因、攻击信息、兵力、队级等必要数据时返回 status=`missing` 与 reason，不推断为零伤亡；堆叠兵力不足以吸收全部损失时返回 status=`incomplete` 与 unallocated 差额。

同一战斗事件只掷一次骰：`LAB.moraleEvent` 按事件编号登记修正来源，同一来源只生效一次，不同来源合并（20.1.6）。`LAB.moraleResolve` 对整个堆叠掷一次（20.1.1），自上而下每通过一层给下一层 +3，某层失败则其下全部失败；精英值（–、11、12、13）忽略负修正，自然 11 总是失败并保留 20.1.3 的两条例外。同一事件重复检定返回 status=`already_resolved`，不重掷。比较用未夹到 0–35 的修正序号（印刷士气 66 遇到正修正仍能通过），夹取后的面值只作显示。印刷士气值的横杠保留原字，表示没有士气值（20.1.2 总是通过），不得补成 0。

最小自造验收见 `tests/core/casualty.lua` 与 `tests/core/morale.lua`，覆盖 T03–T06、T21。

## 完整射击流程与同时射击快照（T07，15.1–15.7）

`LAB.shooting` 只在加载时构造一次（`dofile(".../rules/shooting.lua")({ fire = ..., casualty = ..., morale = ... })`，构建器自动注入；`fire` 必需，`casualty`、`morale` 可缺省）。它**不重写查表逻辑**：比率列的选取、列移与骰移、单元格判定全部交给 `engine/fire.lua`（`fire.resolve`、`fire.shift_dice`），本模块只负责 15.4 之外的前后段——射程与弧、火防、密度、火力值、合射、快照与环节收尾。四张表（`fire_table`、`fire_value`、`fire_defense`、`density`）都由调用方经 `inject` 注入，核心不含任何作品表值。

| 接口 | 输入 | 输出 |
|---|---|---|
| `shooting.options(opts)` | `opts`（可缺省）、`opts.optional`（可缺省） | status=`ok`／`invalid`、`optional`（已启用的可选规则）、`explicit_off`（显式写 false 的规则名）。未知规则名返回 `invalid / unknown_optional_rule`，非布尔值返回 `invalid / optional_rule_must_be_boolean` |
| `shooting.range(spec)` | `ranges = {short, medium, long}`（正整数，`short ≤ medium ≤ long`）、`distance`（非负整数格数） | status=`ok`／`missing`／`invalid`、`band`、`limit`。缺表 `ranges_missing`、缺距离 `distance_missing`、端点不递增 `range_bounds_must_ascend`、超出 `distance_out_of_range`；不把缺值当 0 |
| `shooting.arc(spec)` | `front_arc`（合法朝向列表，可为空表）、`direction`（`front`／`flank`／`rear`） | status=`ok`／`none`／`missing`／`invalid`、`flank`。不在正面弧内返回 `none / outside_front_arc`（15.5.1）；缺弧、缺方向、未知方向显式报缺 |
| `shooting.fireDefense(lookup, spec)` | `spec.personnel`（兵种列表或单个 `kind`）、`formation`、`terrain`、`facing`；表行键 `兵种…\|阵型` | status、`defense`、`row_key`。行可以是 `{defense = N}`，也可以给 `cells[地形\|朝向] = {defense = N}`。多兵种先按调用方给出的行键、再按固定兵种顺序（infantry／cavalry／artillery／caisson）找行；缺表、缺行、缺格、缺朝向、未知阵型各自显式报缺。15.7.1 第 1 项（侧射视同纵队）与第 4 项（步炮同格用单独一行）靠调用方的格键／行键声明，本接口只查表 |
| `shooting.denseDefense(spec)` | `formation`、`strength`（该格全部兵力点，按 15.7 炮兵不折算 6 倍） | status、`row_formation`、`defense`、`requires_table`、`rule`。15.7.1 第 2 项：横队兵力点 > 6 的格子按纵队查表（`row_formation = "column"`，仍需要火力防御表）；第 3 项：方阵兵力点 > 9 时火防固定为 4（`requires_table = false`，不需要表，缺表也不报缺）。两项只看整格兵力点与阵型，故由核心改判；缺兵力、未知阵型显式报出 |
| `shooting.density(spec, table)` | `spec.strength`（目标格兵力点）、表的 `cells = { {lower, upper, modifier}, ... }` | status、`modifier`、`reason`。≤9 点且不落在任何档时返回 status=`ok`、`modifier=0`、`reason="density_below_dense_threshold"`（15.7 明文阈值，非缺数据）；>9 点不落档返回 status=`missing / density_band_missing`。区间须递增不重叠 |
| `shooting.fireValue(lookup, spec)` | `row_key`、`firing_points`（缺省用 `strength`）、`printed_fire`、`kind`、`formation`、`state`、炮兵另需 `artillery_state`／`has_ammo`，可选规则的已启用表 `opts.optional` | status=`ok`／`none`／`missing`／`invalid`、`value`、`multiplier`、`points`、`value_formula`、`first_fire`、`rule`。行模式 `multiplier`／`printed`／`none`；`none` 带条款标签（如 12.12.3 PGD、12.8.4 行军队列、15.5.4 突击中、18.2 挂车炮兵、15.5.5 无弹炮兵、15.6.3 无火力值）。缺值一律报 `missing`，不当作 0 |
| `shooting.combine(spec)` | `firepower`、`defense`、有序双骰、`roll_modifier`、`column_shift`、`table` | status=`result`／`no_loss`／`blank`／`missing`，以及 `result_code`、`effects`、`cell`、`trace`（含 `ratio_limits`）。15.4.3 下限低于表上最低列时返回 `missing / ratio_below_minimum_column`；真实比率高于最高列时 `trace.ratio_limits.capped_to_10_to_1 = true`（仍取表上最高列） |
| `shooting.snapshot(spec)`／`shooting.create(spec)` | `phase_id`、`shooters`、`targets`、可选 `opts`、`inject` | status=`ok`／`missing`／`invalid`、快照对象。`create` 另建环节队列。兵力为 0 的射手进 `skipped_shooters`（`destroyed_has_no_strength`，17.3.5），不当作缺数据；其余缺项逐个显式报缺 |
| `shooting.resolveAttack(phase, spec)` | 快照、`shooter_hex`／`shooter_side`（可加 `shooter_unit`）、`target_hex`、有序双骰、可选 `column_shift`／`dice_shift`／`rule`／`event_id`／`target_kind`／`target_band`／`target_state`／`target_stack` | status=`result`／`no_loss`／`blank`／`none`／`missing`／`invalid`。只读快照冻结值；同格有资格射手合并（15.4.2）。命中登记为 `pending`，**不立即扣损**（15.5）；空白与明确无损登记到 `skipped` |
| `shooting.endPhase(phase)` | 快照 | status=`ok`／`incomplete`／`missing`／`invalid`（重复调用为 `already_finalized`）。统一落实全部 `pending` 损失，`losses_total` 为实际落实数、`losses_queued` 为火力结果产生的总数；`missing`／`unallocated` 分别报未能落实的原因与差额。另产出 `pending_shifts` 与士气交接登记 |

### 可选规则开关（15.3.1 首发射击）

15.x 里的「可选」条文必须是**显式开启**，默认走标准流程：

```lua
shooting.create({ phase_id = "p1", shooters = ..., targets = ..., opts = { optional = { first_fire = true } } })
```

- 开关位置与取值：`opts.optional.<规则名> = true`，规则名只认 `first_fire`（15.3.1 首发射击）。当前唯一的可选项就是它，故不再加第二层结构；新增可选项时在 `OPTIONAL_RULES` 里显式登记。
- 默认（`opts` 缺省、`opts.optional` 缺省、或 `optional = {}`）一律等于标准流程，**不等价于开启**。
- 显式写 `false` 合规：接受、记录进返回的 `explicit_off`，但不产生效果，便于调用方核对配置。
- 未登记的规则名返回 `invalid / unknown_optional_rule`；非布尔取值返回 `invalid / optional_rule_must_be_boolean`。这两种情况都不猜、不静默忽略。
- 取值随快照冻结：`create` 之后改调用方传入的 `opts` 表不影响本环节；环节内也不回写冻结兵力／阵型（15.3.1 只读一次「本剧本此前是否射击过」）。
- 开启与未开启都各有测试用例，且开启不会改变未开启者的既有结果（`tests/core/shooting.lua`）。

### 同时射击快照与环节收尾（T07、15.5）

- 环节开始时一次性冻结每个射击者的兵力、阵型、朝向、射击弧、状态、炮兵状态与弹药、火力值行键、是否突击中、此前是否射击过，以及每个目标格的兵力点、兵种构成、阵型、地形、朝向与堆叠。
- 还击一律取快照值：被扣 1 点后的单位仍以快照的兵力与原阵型还击；同一目标格被多次射击时损失经 `strength_ledger` 累加，**同一份损失只扣一次**。
- 顺序无关：先射哪个目标、谁先谁后都不改变结果，测试里两种顺序给出同样的快照与落实结果。
- 15.4.1（同一目标格一次有意攻击）、15.5.2（每个射击格每环节一次火力攻击）、15.5.3（多格射击单位不得两次打同一目标单位）在提交时刻显式拒绝，返回 status=`invalid` 与条款标签。`targets[].allow_repeat` 只放开 15.4.1 的「同一目标格第二次攻击」，不放开 15.5.2 与 15.5.3；15.5.3 按射击单位 id 汇总判定，目标单位身份由 `targets[].unit_id` 给出，给不出时退回按目标格判定。
- 缺失的堆叠、堆叠兵力不足、缺整套表等一律显式报缺或返回 `incomplete`，不静默截断为 0 伤亡。

最小自造表验收见 `tests/core/shooting.lua`，覆盖 T07、T02、T21；15.4 的算例（火力 18、火防 7、目标 11 点、原骰 43、密度 +3）与 15.4.3 的上下限都在其中。15.7.1 第 2、3 项（>6 点横队按纵队、>9 点方阵火防为 4）由 `shooting.denseDefense` 直接改判并有专门用例；第 1、4 项由调用方的表格／行键声明。不得提交原始表卡或未经核准的表格数值。
