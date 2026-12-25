# UI 体检与图包显示清单

> 日期：2026-12-25 · 范围：`E:\拿破仑兵棋\lab-tts` 的 TTS 面板（`tts/assembly.lua`、`tts/panel.lua`、`tts/global.lua`）与图包实物（`E:\拿破仑兵棋\图包合并\pack-base.json`，1989 个顶层物件）
> 行号基线：`5ff882b`。图包侧不改朋友的 `pack-base.json`，增强都在 `inject_pack.py` 里做。
> 一句话结论：面板缺一条「做完动作 → 回到阶段条」的闭环（P1），外加撤销/收起/长文案三处可用性缺口；图包缺「怎么玩」的说明卡，7 份 PDF 全无标题。
>
> **落地状态（本文件写完后同一批做完）**：第二节 P1 + P2×2 + P3×3 全部修完（`tts/assembly.lua`、`tts/panel.lua`），补 5 条用例（`tests/tts/turn_panel.lua` ⑧–⑫、「袋里还剩 N 张签」断言），全量 `runlua` 两处 `LUA_RUN_OK`；第三节「操作速查卡」与「PDF 标题」已在 `inject_pack.py` 落地（7 本 PDF 有标题、桌面新增 1 张速查卡），图包自检 23/23。第二批补做「当前行动方」（见第 32 行说明），用例 ⑭；`inject_pack.py` 的 `panelOpts` 配上 `sideColors = { FR = "Blue", RU = "Red" }`。第三批补做「VP / 胜负台账」（见第 46 行说明）：`tts/vp_ledger.lua` + `titles/moscowa/rules/victory.lua` + 面板计分页，用例 `tests/tts/vp_ledger.lua`，速查卡补「计分」一条。至此本清单内项目全部落地。

---

## 一、面板现在有什么

| 区块 | 内容 |
|---|---|
| 常驻阶段条 | 回合 + 阶段、当前签文案、「推进到下一阶段 / 开始第 1 回合」、认不出先动方时的「法军先动 / 俄军先动」、「该签完成，抽下一张」、「设定阶段…」 |
| 管理员设定屏 | 原地换成 6 个阶段按钮 + 「返回」，只有 host 可点，`panel_height = 480` |
| 动作面板 | `choice`（选项按钮）、`missing`（补录输入框）、`done`（选择/骰点/扣弹/原因 + 「知道了」）、违规说明与 `over_mp` 输入框 |
| 附加行 | `notes`（如炮兵将领加成）、机会射击操作条（重新点亮 / 确认开火 / 放弃 + 已点计数） |

单面板、`panelId` 唯一、`rectAlignment="LowerLeft"`、宽 440，动作面板与阶段条互斥。

## 二、要修的问题

| 级别 | 问题 | 证据（`5ff882b`） | 修法 | 验收 |
|---|---|---|---|---|
| **P1** | 点「知道了」后面板消失，阶段条回不来：ack 分支只 `hidePanel()`，`self.current` 不清，之后 `showPhase()` 一律 `noop`。做完第一个结算动作，「推进到下一阶段」就永久消失，只能读档/撤销恢复 | `assembly.lua:2861`；`1996`（current 仅在 present 赋值）；`3084`/`3377`（只有撤销/读档清）；`1634`（current 非空即 noop） | ack 分支清 `current`/`result` 后调 `showPhase()` | 用例：present 一个 `done` 动作 → 点「知道了」→ `panelVisible == true` 且 `lastPanel.result.kind == "status"` |
| **P2** | 撤销没有入口：`undoLast()` 实现完整（含 pendingWriteback、射击历史、反应射击等前置校验），面板/阶段条/物件脚本 0 处按钮 | `assembly.lua:2935` | 阶段条加「撤销上一步」，成功回阶段条、失败把 `reason` 播报到 chat | 用例：做一次动作 → 点撤销 → 状态回滚且阶段条仍在；无历史时按钮给出 `nothing to undo` |
| **P2** | 长文案被裁：面板宽 440、按钮 400、正文 `Text height=40` 且不换行，`移动力越界：超支 2 MP（剩余 3，拟花 5）· 规则 12.4.1` 这类 30+ 字截断，规则条号看不到 | `panel.lua:123`、`127` | 正文高度按字数动态（每约 22 字一行、行高 20），规则条号挪到 `notes` 行 | 用例：给一条 60 字正文，断言 `labBody` 的 height 随字数增大 |
| **P3** | 阶段条的 notes 被丢：`phaseResult` 算了「时间 hh:mm」「已到最后一回合」「剧本已结束＋胜方」，return 时 `notes = {}`，只有 `notes[1]` 塞进标题 | `assembly.lua:1562-1580` → `1601-1609` | notes 全部传下去，`panel_height` 按 notes 行数 + 按钮数算 | 用例：最后一回合时面板同时出现「已到最后一回合」与「时间 hh:mm」 |
| **P3** | 面板没有收起入口，常驻条固定屏幕左下角一直挡地图 | `assembly.lua:1961`（仅内部调用） | 阶段条加「收起」，最小化成一行标题 + 「展开」（`panelMin` 会话态，不入存档） | 用例：收起后 `panel_height` 变小且按钮变成「展开」 |
| **P3** | 抽签时不显示袋里还剩几张签 | `assembly.lua:1760`（`_cupHasSigns` 只回 true/false） | 新增 `_cupSignCount`，阶段条写「袋里还剩 N 张签」；查不到容器不写 | 用例：袋里 2 张签时阶段条出现「还剩 2 张」 |
| **P3** | 阶段条没有「当前该哪一方行动」 | `turn_flow.lua` 无 `active_side` | **已做**：先动方不另立状态，直接读抽取杯（8.9「抽出该签的一方首先移动」）的 `chitState.side`——有签且未结算时正文写「· 当前行动：法军/俄军」，标题按该方着色（`colorForSide`）；签结算完、没有签的阶段（7.3/7.4 双方同时行动）一律不显示，不造假状态 | 用例 ⑭：抽到法军的签 → 正文含「当前行动：法军」且标题非默认色；`done = true` 后该文案消失 |
| **P3**（review 补） | 高度公式没算 `VerticalLayout spacing="8"`：阶段条按每按钮 50、每条 note 26 摊平，按钮/notes 一多就差 4–6px（6 按钮 1 note 给 442、真实 440；5 按钮 2 notes 给 418、真实 424），最后一行贴到 padding 下沿 | `assembly.lua:phasePanelHeight`、`panel.lua:computedHeight` | 改按「元素本体 52/40/24/40 + 8×(元素数−1) + 20 padding」精确算，阶段条与通用面板同口径 | 用例：6 按钮 1 note 时 XML 的 `height` ≥ 440；5 按钮 2 notes 时 ≥ 424 |

## 三、图包里该显示什么

实物清点（`pack-base.json`）：算子 1928（正面图 1928/1928、113 张单面说明卡）、无限袋标记 27 类、袋 4（MU判定袋 `d5e1d0`、法军MU标记 `076c2b`、俄军MU标记 `b67389`、空袋 `681016`）、骰子 4 枚 `Die_6_Rounded`、PDF 7 份、说明卡 3 张、模拟桌 8 件、FogOfWar 2、HandTrigger 4。

| 项 | 现状 | 处置 |
|---|---|---|
| **操作速查卡** | 图包里没有任何“规则引擎怎么用”的文字，玩家不知道拾起即移动、F 翻面=散兵、压格边=两格横队、贴标记=阵型、抽签袋怎么用、面板按钮什么意思、骰子谁掷 | **新增一张 Notecard「操作速查」**（`inject_pack.py` 生成，不动朋友素材），放桌面空位 |
| **PDF 全无标题** | 7/7 `Title=None`，TTS 的 PDF 列表全空白，分不清哪本是规则书 | `inject_pack.py` 按 PDF 的 URL/顺序填 Title（规则书、剧本、图表…） |
| **两张空说明卡** | 「阵营标记」`c1e7a8`、「综合标记`70c1a4` 正文为空 | 记录，交图包作者决定填或删（不擅自删朋友物件） |
| **空袋** | `681016` 内含 0 件 | 同上，只记录 |
| **高亮图例** | 可达域、可反应炮的亮色含义只写在发布说明里 | 写进速查卡 |
| **VP / 胜负台账** | 7.6 结束只把胜方记在状态里，盘面没有 VP 记录物件；`state.ended` 分支要读档带 `ended` 才可达，TTS 层没有 `finishScenario` 入口 | **已做（第三批）**：`tts/vp_ledger.lua`（7.1 七栏权重、7.0 折算）+ `titles/moscowa/rules/victory.lua`（8.2/9.2/10.2/11.2/12.2.2/13.3 六张胜利条件表）+ 阶段条「计分（7.0）」页（记损失 / 记地点 / 选表 / 清零仅 host），台账进存档；只算净差与档位，不改 `ended`、不自动结束（7.6 胜负仍由玩家定）。用例 `tests/tts/vp_ledger.lua` |
| **军士气等级（20.3）** | 编辑器里每个 `CORPS` 标记是玩家手动翻的，程序原来不读也不显示等级 | **已做（第四批，第五批改三级屏）**：编队归属取自 OOB（`归属派生.csv` 营→师→军 + `编制树.csv` 团下营数，`tools/derive_corps_equiv.py` → `titles/moscowa/units/corps_equiv.csv` → 单位 `corps`/`beq`）+ `tts/morale_panel.lua`（盘面统计消灭/PGD 营等值、调 `core` 的 `morale_level.calculate`、轨表外单位报 `unmatched`）+ 阶段条「军士气（20.3）」三级页（汇总列数字 → 一方选军 → 单军手调 ±1/PGD/本军归零仅 host），每屏 ≤6 按钮、`panel_height ≤ 900`；手调键按「阵营:编队」记，PGD 与已损分格。用例 `tests/tts/morale_panel.lua` |

## 四、执行顺序

1. 面板：P1 → P2 撤销 → P2 长文案 → P3 notes → P3 收起 → P3 剩余签数（每步补一条用例）。
2. 图包：`inject_pack.py` 加 PDF 标题与速查卡 → 重建 → `publish_check.py` 加两项检查（PDF 标题非空、速查卡存在）。
3. 收尾：全量 `runlua` 两处 `LUA_RUN_OK`、图包自检全过、更新 `docs/发布说明.md` 与 `docs/后续任务方案.md` 基线、提交推送 `origin main`、产物同步 `Saves\LAB-Moscowa-release.json`。

## 五、不做什么

- 不改朋友的 `pack-base.json`，不删空卡/空袋。
- 不新造第二块面板；收起/展开、设定阶段都在同一块面板里原地换。
- 不给「当前行动方」造假状态：没有规则状态就不显示。
- 阶段条不写规则查询入口，规则细节看发行说明与规则书（沿用既有口径）。