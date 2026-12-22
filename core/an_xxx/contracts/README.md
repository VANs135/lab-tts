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
| `LAB.artillery.*` | 炮兵状态、射程段、合射与可用次数、相邻抵近列移、弹药与补给、反炮兵、跳弹、毁炮、志愿炮手、榴弹炮散射、起火与灭火（18.1–18.15、7.5.6，可选规则开关见下节） | status、逐项 trace、扣弹与补给记录、逐格跳弹结果、起火标记与灭火结果；缺补给／口径／路线／表显式报缺 |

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

### 士气检定的两个通用扩展点（强制结果、失败后果的局部替换）

`morale.resolve` 的堆叠条目除 `id`／`morale`／`state`／`auto_pass` 外还接受两项**通用**（不含任何作品语义）的可选声明：

| 字段 | 取值 | 语义 |
|---|---|---|
| `forced_outcome` | `"pass"`／`"fail"` | **强制结果**：跳过掷骰比较，直接给出该结果；结果条目标 `forced = true` 与 `forced_outcome`。自然 11（20.1.3）不再介入（标 `forced_skips_natural_11`），20.1.1 的链式语义照旧（通过给下一层 +3，失败则其下全败）。没有印刷士气值的单位（20.1.2 总是通过）不接受 `forced_outcome = "fail"`，报 `invalid / forced_outcome_conflicts_with_no_morale_value` |
| `on_failure` | `{ state = "keep" }` | **失败后果的局部替换**：失败时保持当前状态、不做 20.1.4 的状态迁移，结果条目标 `state_kept = true` 且 `next_state` 等于原状态；当前状态未知时只标 `state_unknown`，不假设为良好秩序。检定成败本身仍如实记为 `fail` |

- 取值不合法一律显式报错（`unknown_forced_outcome`、`forced_outcome_conflicts_with_auto_pass`、`on_failure_must_be_a_table`、`unknown_on_failure_key_<名>`、`unknown_on_failure_state`），不猜、不静默忽略。
- 与 20.1.1 的先后：上方单位失败已判本层失败时，链式语义优先，条目带 `forced_deferred_to_stack_failure = true` 与调用方声明的 `forced_outcome`，声明不被静默丢弃。
- 这两个字段只**改结果**、不改数值，也不带任何作品条件；具体哪条专规用它们属作品侧（本仓用例：`titles/moscowa/rules/redoubt.lua` 以 `on_failure = { state = "keep" }` 实现 4.12「大多面堡守军抵抗失败仍抵抗」）。
- 最小自造验收见 `tests/core/morale.lua`（强制通过／强制失败、自然 11 跳过、链式让位、无士气值冲突、状态保持、未知状态与非法取值）。
- 核心只保证「声明不被静默丢弃、结果如实标出」，**不解释**这些声明背后的条号：装了作品语义的模块（如 `titles/moscowa/rules/redoubt.lua`）可以在**不改通规**的前提下自行把 4.12 的后果（防御射击是否加倍、位移档数）挂在自己的返回值上，并在强制结果模式下拒绝推断这些后果。

## 完整射击流程与同时射击快照（T07，15.1–15.7）

`LAB.shooting` 只在加载时构造一次（`dofile(".../rules/shooting.lua")({ fire = ..., casualty = ..., morale = ... })`，构建器自动注入；`fire` 必需，`casualty`、`morale` 可缺省）。它**不重写查表逻辑**：比率列的选取、列移与骰移、单元格判定全部交给 `engine/fire.lua`（`fire.resolve`、`fire.shift_dice`），本模块只负责 15.4 之外的前后段——射程与弧、火防、密度、火力值、合射、快照与环节收尾。四张表（`fire_table`、`fire_value`、`fire_defense`、`density`）都由调用方经 `inject` 注入，核心不含任何作品表值。

| 接口 | 输入 | 输出 |
|---|---|---|
| `shooting.options(opts)` | `opts`（可缺省）、`opts.optional`（可缺省） | status=`ok`／`invalid`、`optional`（已启用的可选规则）、`explicit_off`（显式写 false 的规则名）。未知规则名返回 `invalid / unknown_optional_rule`，非布尔值返回 `invalid / optional_rule_must_be_boolean` |
| `shooting.range(spec)` | `ranges = {short, medium, long}`（正整数，`short ≤ medium ≤ long`）、`distance`（非负整数格数） | status=`ok`／`missing`／`invalid`、`band`、`limit`。缺表 `ranges_missing`、缺距离 `distance_missing`、端点不递增 `range_bounds_must_ascend`、超出 `distance_out_of_range`；不把缺值当 0 |
| `shooting.arc(spec)` | `front_arc`（合法朝向列表，可为空表）、`direction`（`front`／`flank`／`rear`） | status=`ok`／`none`／`missing`／`invalid`、`flank`。不在正面弧内返回 `none / outside_front_arc`（15.5.1）；缺弧、缺方向、未知方向显式报缺 |
| `shooting.fireDefense(lookup, spec)` | `spec.personnel`（兵种列表或单个 `kind`）、`formation`、`terrain`、`facing`、可选 `row_suffix`；表行键 `兵种…\|阵型`（给了 `row_suffix` 时是 `兵种…\|阵型\|row_suffix`） | status、`defense`、`row_key`。行可以是 `{defense = N}`，也可以给 `cells[地形\|朝向] = {defense = N}`。多兵种先按调用方给出的行键、再按固定兵种顺序（infantry／cavalry／artillery／caisson）找行；缺表、缺行、缺格、缺朝向、未知阵型各自显式报缺。`row_suffix`（可选、必须是非空字符串）只由调用方声明、由核心原样拼进行键：核心**不解释**第三段的含义，用于让作品侧把「按状态／装备状态／混编单独列行」的表格行接进来（本仓用例：`titles/moscowa/rules/fire_defense.lua`）。15.7.1 第 1 项（侧射视同纵队）与第 4 项（步炮同格用单独一行）靠调用方的格键／行键声明，本接口只查表 |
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

- 开关位置与取值：`opts.optional.<规则名> = true`，射击层注册表里只认 `first_fire`（15.3.1 首发射击），故不再加第二层结构；新增可选项时在 `OPTIONAL_RULES` 里显式登记。**15.3.1 不是全规则里唯一的可选条文**：炮兵层另有 `howitzer`（18.15.2 榴弹炮分队，默认关闭，见下文「可选规则开关（18.15.2 榴弹炮分队）」），规则书里明示「——可选」的至少还有 8.4.1.1 团队游戏与 8.4.1.2 秘密创建 MU（属指挥／建组条文，尚未实现）。各层各自持有 `OPTIONAL_RULES`，互不合并。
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

## 炮兵衔接层（T09 部分已有、T21；18.1–18.15、7.5.6）

`LAB.artillery` 只在加载时构造一次（`dofile(".../rules/artillery.lua")({ fire = ..., shooting = ..., casualty = ..., morale = ..., opportunity = ... })`）。`fire`（`engine/fire.lua`）必需：比率选列、列移与骰移、单元格判定一律走它，本模块不重写。其余依赖可缺省，缺失时相应分支显式返回 `missing`（如 `shooting_module_not_injected`、`morale_module_not_injected`）。各表（火力表、火防表、密度表、反炮兵表、毁炮表、榴弹炮散射表、次级爆炸表）由调用方注入，核心不含任何作品表值。

已在其他模块实现、本模块只做衔接或校验的条文：18.7 射程段边界（`shooting.range`、`casualty.BANDS`）、18.8.1 机会射击的抵近列移（`opportunity.opportunityFire`／`defensiveFire`）、18.10.5 近战炮兵承担全部损失（`casualty`）、15.5.5 与 18.14 机会射击不扣弹（`shooting.fireValue`／`opportunity.fire`）、15.4 选列与查表（`engine/fire.lua`）。这些不在本模块复制第二份。

| 接口 | 输入 | 输出 |
|---|---|---|
| `artillery.options(opts)` | `opts`（可缺省）、`opts.optional`（可缺省） | status=`ok`／`invalid`、`optional`（已启用的可选规则）、`explicit_off`（显式写 false 的规则名）。未知规则名返回 `invalid / unknown_optional_rule`，非布尔值返回 `invalid / optional_rule_must_be_boolean`；错误按规则名字典序报出，便于复现 |
| `artillery.state(spec)` | `unit`、`kind`（给了就必须是 `artillery`）、`state`（`limbered`／`deployed`）、`action`（`fire`／`limber`／`deploy`／`move`）、`action` 为 `fire` 时的 `has_ammo` | status、`can_fire`、`rule`、`prompts`。18.2 挂车炮兵返回 status=`none`／`limbered_artillery_cannot_fire`；15.5.5 无弹药返回 status=`none`／`artillery_has_no_ammo`；`action = "fire"` 而 `has_ammo` 缺失返回 status=`missing`／`has_ammo_missing`，不猜成有弹或无弹 |
| `artillery.band(spec)` | `ranges`（`short ≤ medium ≤ long`）、`distance` | 直接转发 `shooting.range` 的结果并在 trace 标注 `clause = "18.7"`、`delegated_to = "shooting.range"`；未注入 shooting 时返回 `missing / shooting_module_not_injected` |
| `artillery.combine(spec)` | `target.hex`、`ranges`、`guns`（`unit`、`kind`、`state`、`has_ammo`、`distance`、`printed_fire`、可选 `los`／`caliber`）、可选 `cooperating`（同格步兵） | status、`eligible`（含 `band`）、`excluded`（逐项条款标签：18.2／15.5.5／18.3／15.5.1）、`combined`、`firepower_total`、`bands`／`uniform_band`、`same_hex`。任一炮连缺 `state`／`has_ammo`／`distance`／`printed_fire` 即 status=`missing`／`gun_fields_missing`，`firepower_total` 保持 nil 而不当作 0 火力；15.7.1 第 4 项的同格步兵标 `separate_attack = true`，不并入炮兵合射 |
| `artillery.availableShots(spec)` | `guns`（`unit`、`shots_limit`、`shots_used`） | status、逐炮 `remaining`／`exhausted`、`remaining_total`、`exhausted_units`。缺字段报 `missing / shots_fields_missing`；`shots_used > shots_limit` 报 `invalid / shots_used_exceeds_limit` |
| `artillery.adjacentShift(spec)` | `artillery`（布尔）、`target_adjacent`（布尔）、`fire_kind`（`offensive`／`defensive`／`opportunity`）、可选 `disorder_by_resistance` | status、`column_shift`（命中为 2）、`rule`（18.8／18.8.1／18.8.2）。三项输入任一缺失即 `missing`，未知 `fire_kind` 即 `invalid`；18.8.1 的实算仍在 `opportunity`，此处只统一入口与标注 |
| `artillery.ammo(spec)` | `gun`（`unit`、可选 `nationality`／`caliber`／`ammo_remaining`）、`has_ammo`、`fire_kind`、可选 `supply`、可选 `track_remaining`（默认 true） | status、`ammo_spent`、`remaining`、`exhausted`、`supply`。机会射击 `ammo_spent = 0`（`opportunity_fire_consumes_no_ammo`）且仍要求 `has_ammo = true`；进攻／防御射击扣 1。弹药车（`source = "caisson"`）逐项核验 `distance ≤ max_distance`、国籍、口径、`route`、`forbidden_edges`、`zoi_hexes`，缺项各自报 `missing`，越野／越 ZOI／超距报 status=`none`；弹药不足报 `incomplete`／`ammo_insufficient` 与 `shortfall` |
| `artillery.resupply(spec)` | `die`（1–6）、可选 `table`／`condition`／`success_dice`、可选 `gun` | 18.14.3：`resupplied`、`source`。成功点数由注入表命中或调用方的 `success_dice` 决定，通规不写死；缺表报 `missing / table_missing` |
| `artillery.counterBattery(spec)` | `table`（`cells` 以有序双骰为键，或 `ranges` 递增区间）、`dice`（自然骰 11–66）、可选 `target` | status=`result`／`ok`／`none`／`missing`／`invalid`、`code`、`effects`、`natural_high`。18.6 只认自然骰：传入 `dice_shift` 报 `invalid / counter_battery_uses_natural_dice_only`；缺表报 `missing / table_missing`，未命中单元格报 `missing / table_cell_missing` |
| `artillery.ricochet(spec)` | `trajectory`（有序格列表，格可带 `stops_ricochet`）、`distance_start`、`ranges`、`has_ammo`、`recompute(hex_entry, index, ctx)` 回调（可由 `artillery.ricochetRecompute` 充当，或由调用方自接 shooting／fire／casualty） | status=`ok`／`incomplete`／`missing`／`none`、`ammo_deducted = 1`、`targets`（逐格结果，首格 `ammo_spent = 1`、后续格 `ammo_spent = 0`）、`skipped`（阻断格之后 `trajectory_stopped`）、`unresolved`。**一条弹道只扣一次弹**；未注入 `recompute` 报 `missing / recompute_not_injected`，逐格无法结算的进 `unresolved` 并整体 status=`incomplete` |
| `artillery.ricochetRecompute(hex_entry, index, ctx)` | `hex_entry`（`hex`、`terrain`、`stops_ricochet`、`empty`／`occupied`／`units` 之一显式声明本格无单位、`target`＝`firepower`／`defense`／`dice`／`table`／可选 `column_shift`／`dice_shift`／`stack`、可选 `attack`＝`event`／`kind`／`cause`／`band`）、`index`、`ctx`（由 `M.ricochet` 填好：`index`／`hex`／`distance`／`band`／`ammo_spent`） | 18.9 的**默认逐格重算回调**（用法 `recompute = artillery.ricochetRecompute`）：接 `engine/fire.lua` 的 `resolve`（15.4 选列与查表的唯一实现）并交 `casualty.allocate`（17.1／17.1.1.1）。阻断格且本格无目标返回 `none / ricochet_stopped_by_terrain`（`trajectory_stops = true`）；显式空格的格返回 `ok / no_target_in_hex`（`losses = 0`），**占用未知**报 `missing / target_or_empty_hex_missing`；命中格带 `fire_status`／`result_code`／`effects`／`losses`／`band`，给了 `attack` 时落损并带 `casualty`／`casualty_status`；缺火力表报 `table_missing`、缺 casualty 模块报 `casualty_module_not_injected` |
| `artillery.destroy(spec)` | `table`（`cells` 以单骰 1–6 为键或 `ranges`）、`die`（1–6）、`gun` | status、`code`、`effects`。18.11 单骰：非 1–6 报 `invalid / die_must_be_a_single_d6`（合法的有序双骰 65 不算单骰）；缺表报 `missing / table_missing`。18.12 刺塞火炮表的行式条目按 `condition` 筛选（条件字符串由调用方原样传入） |
| `artillery.volunteerGunners(spec)` | `gun`（`unit`、`gunner_losses`）、`napoleon_present`（布尔）、`old_guard`（布尔）、`pool.strength_points`、可选 `ratio.strength_points_per_casualty`（默认 2） | status、`applicable`、`casualties_restored`、`strength_points_spent`。18.13 是**常规条文**（不在 OPTIONAL_RULES）：前提不是开关而是证据，`napoleon_present`／`old_guard`／`gunner_losses`／`pool` 任一缺失即 `missing`，在场或身份不满足返回 status=`none`；17.4 老近卫军损失减半的倍数默认「扣 2 兵力点补 1 炮兵伤亡点」，兵力不足报 `incomplete`／`insufficient_strength_points` 与 `shortfall` |
| `artillery.resupply(spec)` | `die`（1–6）、可选 `table`／`condition`／`success_dice`（调用方给出的成功点数列表）、可选 `gun` | 18.14.3：status、`resupplied`、`source`（`table`／`caller_success_dice`）。成功骰点不写死在通规：命中注入表的单元格即成功，行内 `resupplied = false` 可显式否定，或由调用方给 `success_dice`；两者都没有报 `missing / table_missing`，缺骰报 `missing / die_missing` |
| `artillery.howitzer(spec)` | `opts`、`dice`、可选 `dice_scale`（默认 `order_2d6`，另有 `sum_2d6`／`single_d6`／`zero_to_nine`）、`table`（散射表）、可选 `row_table`（默认 `drift`）／`condition`／`direction`／`target`／`secondary` | 未启用返回 status=`none`／`optional_rule_not_enabled`；启用后 status=`result`、`drift`（`direction`／`distance`／`direction_source`／`dice_scale`）、`secondary_explosion` 与 `secondary_status`。方向可来自单元格 `direction`（`direction_source = "table"`）或调用方 `spec.direction`（`"caller"`），两者都缺报 `missing / drift_direction_missing`；格数取 `distance`，行式表的 `drift_hexes` 会被读取，两者都缺报 `missing / drift_distance_missing`；未知 `dice_scale` 报 `invalid / unknown_dice_scale`，骰点越过该刻度报 `invalid / dice_out_of_scale_<名>`；未给次级爆炸表时 `secondary_status = "missing"`／`secondary_dice_missing`，不当作「无爆炸」 |
| `artillery.ignition(spec)` | `attack`（本接口只接受 `howitzer`）、`dice`（自然骰）、`target`（`hex`、`terrain`、可选 `units`／`occupied`／`already_lit`）、可选 `event_id`／`stack` | 18.15.5：自然 65 或 66 且地形为 `town`／`village` 时 status=`result`、`ignited`、`marker = {kind = "fire", hex}`；**空格也放标记**（`units` 缺失或为空不算缺数据，`empty_hex_marked`）；`already_lit` 时 status=`ok`、`duplicate = true`、`marker_added = false`（不重复叠加）；非榴弹炮攻击报 `none / only_howitzer_attacks_ignite`，非可燃地形报 `none / terrain_not_ignitable`。起火引发的士气后果只登记 `morale_hook`（事件编号、原因、条款），修正值不猜 |
| `artillery.extinguish(spec)` | `hexes`（`hex`、`die` 1–6）、可选 `morale_event`／`morale_input`、可选 `roll_if_morale_fails` | 7.5.6：先检定士气再逐格掷单骰，5 或 6 灭火；返回 `hexes`（逐格 `extinguished`／`rolled`）、`morale`、`extinguished_hexes`。缺单骰报 `missing / fire_hex_die_missing`；给了士气输入却没注入 morale 模块报 `missing / morale_module_not_injected`。士气是否失败按 `morale.resolve` 返回的 `failed` **数组**语义判定（`#failed > 0`），并兼容 `status = "failed"` 与布尔两种历史形状；空数组、缺省或 `nil` 都视为未失败。士气检定失败时默认不再掷灭火骰（`rolled = false`，逐格 `reason = "morale_failed"`），调用方可用 `roll_if_morale_fails = true` 覆盖——这是条文歧义的取值，见下 |
| `artillery.planAttack(spec)` | `gun`、`target`、`ranges`、`fire_kind`、可选 `supply`／`opts`／`howitzer`（本次攻击显式要求榴弹炮模式时才给） | status、`plan`（含 `band`、`column_shift`、`ammo_spent`、`remaining`、`howitzer_enabled`／`howitzer_requested`／`howitzer_status`，以及**冻结的** `optional`）、`steps`（按 18.1→18.2→18.7→18.8→18.14→18.15.2 排序，逐步 status 与 reason）、`problems`、`table_requirements`、`pending`、`delegates`。只登记待办与要注入的表，不选列、不查火力表、不落损：15.4 交 `engine/fire.lua`，损失交 `casualty.lua`，士气交 `morale.lua`，机会射击交 `opportunity.lua` |
| `artillery.createPhase(spec)` | `phase_id`、`shooters`、`targets`、可选 `opts`／`inject`／`parse`（同 `shooting.create`） | 15.5：**只转发** `shooting.create` 建同时射击快照并标注条款；未注入 shooting 报 `missing / shooting_module_not_injected` |
| `artillery.resolveAttackPlan(spec)` | `plan`（`planAttack` 的返回或其 `.plan` 表）、`phase`、`shooter_hex`、`shooter_side`、`dice`、可选 `shooter_unit`／`target_hex`（缺省取 `plan.target_hex`）／`column_shift`（覆盖计划）／`dice_shift`／`rule`／`event_id`／`target_kind`／`target_state`／`target_stack`／`attack` | 18.7／18.8／15.4：把计划接到 `shooting.resolveAttack`；`attack.band`（传为 `target_band`）取 `plan.band`（`short|medium|long`），列移取 `plan.column_shift`，结果带出 `attack_band`／`ammo_spent`（扣弹仍由调用方记账，18.14）。缺 shooting 报 `shooting_module_not_injected`、缺计划报 `plan_missing`、缺快照报 `phase_missing`、缺射程段报 `plan_band_missing`、段名非法报 `invalid / plan_band_must_be_short_medium_or_long`、缺列移报 `plan_column_shift_missing` |
| `artillery.endPhase(phase)` | `phase`（`shooting.create` 返回的快照） | 15.5：**只转发** `shooting.endPhase`（损失经 `casualty.allocate` 统一落实、位移进待办）；未注入 shooting 报 `missing / shooting_module_not_injected` |
| `artillery.opportunityFire(spec)`／`artillery.defensiveFire(spec)` | 同 `opportunity.opportunityFire`／`opportunity.defensiveFire` | 15.6／18.8.1／18.14：**只转发**机会射击（½ 强度、不扣弹、相邻抵近右移两列）与防御射击（按次扣炮兵弹药）；缺 opportunity 报 `missing / opportunity_module_not_injected`，列移与扣弹仍只在 `opportunity.lua` 实现，炮模块不重算 |

### 注入表形状（炮兵各接口通用）

三种形状都接受，按 `cells` → `rows` → `ranges` 的顺序查找，命中即返回；都没命中报 `missing / table_cell_missing`，缺表报 `missing / table_missing`，表里没有任何可查形状报 `missing / table_has_no_cells`：

- `cells`：以骰点为键（如 `cells["65"]`，也接受字符串形式），条目必须显式声明 `kind`（`result`／`no_effect`／`blank`）。
- `rows`：数组形式，条目用 `dice`（整数、区间串 `"1-2"`、单值串 `"9"`）或 `range`／`lower`+`upper` 声明命中范围，可选 `condition` 与 `table` 作为筛选键（`destroy` 用 `condition`，`howitzer` 用 `row_table`，默认 `drift`）。缺 `kind` 但有可读字段（`code`／`effects`／`drift_hexes`／`ammo`／`modifier`／`resupplied`／`destroyed`）时补成 `result` 并在条目上标 `synthesized_kind = true`；两者都没有报 `missing / table_row_kind_missing`。这与仓库 `tables/db` 下已转录的炮兵表同形（`anxxx.artillery_fire_range`／`anxxx.artillery_ammo`／`anxxx.howitzer_drift`／`anxxx.spike_guns`／`moscowa.artillery_limber`，状态均为 `transcribed_needs_proofread`）；已转录表的区间串（如 `"6-射程"`）解析不出的行会被跳过，不会误命中。
- `ranges`：`{ {lower, upper, kind, ...}, ... }`，区间须递增不重叠。

调用方若把已转录表直接注入，需要自带一层薄适配：把行里的中文条件串／表名映射成调用方自己的键（`condition`／`row_table`），并补齐表里没有的数据（例如散射表不含方向，需由 `spec.direction` 给出，否则按 T21 显式报缺）。这一层映射表（中文串 → 调用方键、`artillery_fire_range` 分带串 → `ranges`、`artillery_ammo` → 弹药车 `max_distance`／初始弹药、散射表声明 `dice_scale = "zero_to_nine"`）属**专规侧**，通规不得内置作品表值；通规侧只提供上面的调用方键契约与用例，映射与 `tables/db` JSON 装载留待专规段。



### 可选规则开关（18.15.2 榴弹炮分队）

18.x 里登记为可选的只有 **18.15.2 榴弹炮分队**（散射、次级爆炸与 18.15.5 起火这一套）：

```lua
artillery.howitzer({ opts = { optional = { howitzer = true } }, dice = 41, table = drift_table })
```

- 开关位置与取值：`opts.optional.<规则名> = true`，规则名只认 `howitzer`。默认（`opts` 缺省、`opts.optional` 缺省、或 `optional = {}`）一律走标准流程，**不等价于开启**；未启用调用返回 status=`none`／`optional_rule_not_enabled`，`default = "standard_flow"`。
- 显式写 `false` 合规：接受、记录进 `explicit_off`，但不产生效果。
- 未登记的规则名返回 `invalid / unknown_optional_rule`；非布尔取值返回 `invalid / optional_rule_must_be_boolean`。这两种情况都不猜、不静默忽略。
- 取值随计划冻结：`planAttack` 把已启用的可选项写进 `trace.frozen_optional` 与 `plan.optional`，之后改调用方传入的 `opts` 表不影响本次计划；`howitzer` 每次攻击独立判定（开启了但本次未要求 → `howitzer_status = "not_requested"`；要求了但规则未开 → `"none"` 且不算问题）。
- **18.13 志愿炮手不是可选项**：规则书正文只把它挂在「拿破仑棋子在场」与「专规指定为老近卫军」两个前提上，属作品／剧本条件，不是玩家协商开关。故 `OPTIONAL_RULES` 只登记 `howitzer`；把 `volunteer_gunners` 传给 `artillery.options` 会得到 `invalid / unknown_optional_rule`（这是刻意行为，防止把前提条件误做成开关）。

### 缺失不得当零（T21）

- 缺射程段、缺距离、缺状态、缺弹药证据、缺补给（来源／距离／上限／国籍／口径／路线／单骰）、缺表或缺单元格、缺逐格重算回调、缺证据（在场／老近卫军身份／可征召伤亡数／可折算兵力）一律返回 `missing` 或 `invalid` 并附 `reason`，**不静默当 0、不当无事发生**。
- 明确的无事发生与缺数据分开：表内 `kind = "blank"` 返回 status=`none`／`table_blank`，`kind = "no_effect"` 返回 status=`ok`／`no_effect`；自然骰不是 65/66 返回 `dice_not_65_or_66` 的 `ignited = false`，而缺 `dice` 是 `missing / dice_missing`。
- 已登记的条文歧义／待核项（第二段须回核，不影响当前取值可测）：①7.5.6 士气检定失败后是否仍掷灭火单骰，本接口默认不掷、可用 `roll_if_morale_fails` 覆盖；②18.6 反炮兵走自然骰（本接口拒绝 `dice_shift`），但若专规另有骰移须由专规先行算好再传入；③18.9 跳弹的阻断地形判定权在调用方的 `trajectory[].stops_ricochet`；④已转录的散射表用 0–9 骰刻度且 `status = transcribed_needs_proofread`，故刻度由 `dice_scale` 显式声明（默认仍是有序双骰 11–66），校对后如与默认不符请更新调用方声明；⑤散射表不含方向，`howitzer` 的方向须由 `spec.direction` 给出，原表的偏移方向来源待核；⑥17.4 老近卫军损失减半的 2:1 倍数取自规则书，`volunteerGunners.ratio` 可覆盖。
- 18.9 跳弹的逐格条目对调用方是**透传**的：核心只读 `stops_ricochet`／`empty`／`occupied`／`units`／`target`／`attack`，其余字段（作品侧可用来标「本格是下行斜坡边造成的阴影格」等）原样交回 `recompute` 回调。本仓用例：`titles/moscowa/rules/ricochet.lua` 以 `trajectory[].shadow` 实现 4.75 的一格阴影（回调对该格返回 `ok / ricochet_shadow_hex`、`no_effect`、`losses = 0`）。

第一段只交付本模块与本文档；`tests/core/artillery.lua` 尚未新增（`tests/run.lua` 也未改动），用例、薄适配层与专规表数据由第二段补齐。自检在仓库外进行：`D:\VASSAL-3.7.16\.artillery-wip\smoke.lua`（156 项断言，全部通过，含「未知值报 missing 而不是 0」「可选规则默认关闭」「行式表适配」三组），由 `D:\VASSAL-3.7.16\.artillery-wip\driver.js` 在 fengari VM 上执行。
