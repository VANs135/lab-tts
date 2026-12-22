# 图包映射

按图板、算子、标记拆分。逻辑 ID 与桌面 GUID 分离。真实存档及其导出数据放 private/，测试用虚构 GUID。验收 T19、T20。

本目录当前交付**算子层的三层映射与待决状态**：单位定义 → 在局实例 → 桌面 GUID。地图锚点与标记归属随后按同一模式补（格号在 `map/`，标记库在 `units/markers/`）。

## 三层关系

| 层 | 位置 | 稳定性 | 内容 |
|---|---|---|---|
| 单位定义 | `units/*.csv`（`unitId`） | 静态，跨存档不变 | 阵营、兵种、印刷值、编制、团营关系 |
| 在局实例 | `roster.lua`（实例 ID） | 每局重建 | 当前表示、在场状态、当前兵力、累计损失 |
| 桌面绑定 | `roster.lua`（GUID） | 每份存档不同 | GUID → 实例，可重绑 |

实例 ID 由单位 ID 派生，不含 GUID：`<unitId>/regiment`、`<unitId>/battalion-N`、`<unitId>/copy-N`。换存档、换图包副本时只有 GUID 变。

## 文件

| 文件 | 作用 |
|---|---|
| `roster.lua` | 呈现形式切换（12.1）、统计口径（T19）、拆分损失分配（12.1.4）、强制拆分判定（12.1.2）、GUID 绑定与重绑 |
| `pending.lua` | 反应待决状态的保存、恢复、幂等 |
| `tts.lua` | 图格格网常量（`ox/oy/col/row/radius/half`、图幅范围）与适配器配置；真实图板锚点留在 private/ 校准备份，不入库 |
| `fixtures/fictional.lua` | 虚构单位与虚构 GUID，供测试与示例使用 |

## T19 呈现形式与统计

通规 12.1：一个战斗单位若同时有团级与营级棋子，**只能有一种出现在地图上**，另一种必须占据编制展示板的位置（3.3：因伤亡或投降被消灭的单位放回展示板并翻面）。

实例状态只有三种：`onmap`（地图）、`display`（编制展示板）、`box`（盒中，备件）。

- 团级形态只算团，各营在展示板；拆团后只算各营，团上展示板；重组相反。
- 备件永不入选统计，不吃伤亡，也不发起反应。
- 非当前表示即便被接入层误同步成 `onmap`，同样拒收伤亡与反应，不会把损失记到不参与统计的算子上。
- 拆分守恒按 12.1.4：把**拆分前的累积损失**在各营之间尽可能平均分配，不能平均时从编号最老的营（第 1 营）多扣。4/4/4 的团损失 7 点拆为 1/2/2；损失 2 点拆为 3/3/4。合团取各营兵力之和。
- 12.1.2：团损失达到 50% 必须立即拆分，9 个兵力点及以下的团可自愿保持团形态。`mustSplit` 只做判定，拆分本身涉及的 MP、朝向与机会反应归移动层。

`counted(roster)` 返回 `units`（按单位去重）、`instances`（场上枚数）、`strength`（兵力合计）。同名两份团算子同时在图上时，三者分别为 1、1、团兵力。

## T20 待决状态

`pending.lua` 保存的是**决定**，不是界面：行动编号、步骤、作答方、候选项、已定选择、已掷骰、已扣弹、标记在场情况。

- 保存再加载后 `sameDecision` 为真，选择、骰点、弹药用量原样沿用。
- 同一选项重复提交返回 `duplicate`，不改决定；改选另一项被拒。
- 骰点已存在时 `roll` 返回 `reused`，不重掷；弹药扣过一次即锁定。
- 标记丢失后补入只恢复展示，`recompute=false`，结算版本不变。

## 接口速查

```lua
local roster = dofile("titles/moscowa/bindings/roster.lua")
local r = roster.new(units)                       -- units: 静态定义数组
roster.bind(r, guid, instanceId)
roster.counted(r)                                 -- {units, instances, strength}
roster.isActive(r, instanceId)                    -- 是否当前参战表示
roster.split(r, unitId) / roster.merge(r, unitId)
roster.splitStrength(shares, losses)              -- 12.1.4 按损失平均分配
roster.mustSplit(r, unitId)                       -- 12.1.2 是否已达强制拆分
roster.applyLoss(r, unitId, n)                    -- 从当前表示扣
roster.applyLossInstance(r, instanceId, n)        -- 备件返回 ok=false
roster.canReact(r, unitId) / roster.canReactInstance(r, id)
roster.unbind(r, guid) / roster.rebind(r, guid, instanceId)
roster.resolve(r, guid)

local pending = dofile("titles/moscowa/bindings/pending.lua")
pending.new(spec) / pending.choose(p, option, side) / pending.roll(p, tens, ones)
pending.spendAmmo(p, n) / pending.loseMarker(p, id) / pending.repairMarker(p, id, guid)
pending.save(p) / pending.load(data) / pending.sameDecision(a, b)
```

模块只处理数据，不调用 TTS 接口，不读写存档。接入层（`tts/adapter.lua`）负责把物件事件转成实例状态，再调用这里的函数；`tools/build.py` 已将 `roster.lua`、`pending.lua` 与 `tts.lua` 注入 `Global.lua` 的 `LAB.roster`、`LAB.pending` 与 `LAB.titleBindings`。

## 完整示例（虚构）

从一枚虚构团出发，覆盖同图副本、拆营、合团与重绑；数值与 `fixtures/fictional.lua` 一致。

```lua
local roster = dofile("titles/moscowa/bindings/roster.lua")
local unit = {
    id = "tst-FR-101", side = "FR", kind = "步兵",
    strength = 12, battalions = { 4, 4, 4 }, copies = 1,
}
local r = roster.new({ unit })

-- 桌上摆着团算子与同名备件。统计只认团这一份。
roster.bind(r, "tst-a", "tst-FR-101/regiment")
roster.bind(r, "tst-b", "tst-FR-101/copy-1")
roster.counted(r)                              --> units 1, instances 1, strength 12

-- 该团先中 2 点，再拆为三营：损失平均分配，团上编制展示板。
roster.applyLoss(r, "tst-FR-101", 2)
local split = roster.split(r, "tst-FR-101")
split.parts                                    --> 3, 3, 4
roster.counted(r).instances                    --> 3

-- 合团：兵力取三营之和 10，损失 2 点记回团，营回展示板。
roster.merge(r, "tst-FR-101").strength         --> 10

-- 换存档后重绑：只换 GUID，兵力与损失不变。
local reb = roster.rebind(r, "tst-new", "tst-FR-101/regiment")
reb.strength                                   --> 10
reb.losses                                     --> 2
```

## 虚构夹具

`fixtures/fictional.lua` 提供三个单位：带三个营的步兵团、份额不等的骑兵团、无营级替代的炮兵。ID 与 GUID 一律 `tst-` 前缀，与 `units/*.csv` 的真实 `unitId` 无交集，不含贴图地址或存档痕迹；`tests/test_bindings.py` 对这三条做校验。

用例见 `tests/titles/moscowa/bindings.lua`，随 `tests/run.lua` 一起执行。
