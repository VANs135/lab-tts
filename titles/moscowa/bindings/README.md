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
| `roster.lua` | 表示切换、统计口径、损失分配、GUID 绑定与重绑 |
| `pending.lua` | 反应待决状态的保存、恢复、幂等 |
| `fixtures/fictional.lua` | 虚构单位与虚构 GUID，供测试与示例使用 |

## T19 统计口径

一支部队在场内可能有四种表示：团（阵上）、营（拆分后）、备件（同图同名的第二枚）、备用（盒内）。规则只有一条：**只统计当前参战表示**。

- 团级形态下只算团。此时即便营算子已摆上桌，也不计入，直到拆团。
- 拆团后只算各营，团算子转为备用。
- 备件永不入选统计，不吃伤亡，也不发起反应。
- 拆合守恒：拆分按营份额用最大余数法分配，合计等于拆分前兵力；合团取各营兵力之和。

`counted(roster)` 返回 `units`（按单位去重）、`instances`（场上枚数）、`strength`（兵力合计）。同名两份团算子加三个营同时在桌上时，三者分别为 1、1、团兵力。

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
roster.split(r, unitId) / roster.merge(r, unitId)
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

模块只处理数据，不调用 TTS 接口，不读写存档。接入层（`tts/`）负责把物件事件转成实例状态，再调用这里的函数；`dist/` 构建暂不包含本目录，等接入层确定调用点后再挂进 `manifest.json`。

## 虚构夹具

`fixtures/fictional.lua` 提供三个单位：带三个营的步兵团、份额不等的骑兵团、无营级替代的炮兵。ID 与 GUID 一律 `tst-` 前缀，与 `units/*.csv` 的真实 `unitId` 无交集，不含贴图地址或存档痕迹；`tests/test_bindings.py` 对这三条做校验。

用例见 `tests/titles/moscowa/bindings.lua`，随 `tests/run.lua` 一起执行。
