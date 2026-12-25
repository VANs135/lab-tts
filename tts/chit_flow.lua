-- 抽取杯（通规 5.3.11、8.9）：MU 标记与四个行动签同袋，抽出即结算。
--
-- 盘面口径：玩家把各 MU 的副本与四张行动签放进图包的「MU判定袋」，从袋里拖出一枚即为抽取
-- （对应原文"抽取杯"）。抽出什么按物件名判定——图包里四张签的物件名是「领袖」「重新集结」
-- 「火炮」「援军」；MU 副本的名字是编号，本作不要求补编号，所以按"自由 MU"处理：只记下是哪
-- 一方抽的，不核对具体是哪一支 MU，成员由玩家按 8.4 自己挑。
--
-- 本模块只回答两件事：现在抽到的是哪张签、这张签期间盘面允许哪些动作。不碰 TTS 对象，
-- 也不替玩家判定签内细则（重组路线是否合规、指挥范围这些仍归玩家），能判的边界写在
-- ALLOWED 里，条号跟着走，玩家点不动时能直接回查原文。
local M = {}

-- 8.9.1–8.9.4：四张行动签。
M.SIGNS = { "leader", "reorganization", "artillery", "reinforcement" }
M.SIGN_NAMES = {
    leader = "指挥官签",
    reorganization = "重组签",
    artillery = "炮兵签",
    reinforcement = "增援签",
}
M.SIGN_RULES = { leader = "8.9.1", reorganization = "8.9.2", artillery = "8.9.3", reinforcement = "8.9.4" }

-- 图包物件名 → 签。按子串匹配，物件名带前后缀也认。
M.NAME_TO_SIGN = {
    { "领袖", "leader" },
    { "指挥官", "leader" },
    { "重新集结", "reorganization" },
    { "重组", "reorganization" },
    { "火炮", "artillery" },
    { "炮兵签", "artillery" },
    { "援军", "reinforcement" },
    { "增援", "reinforcement" },
}

-- 每张签期间放行的盘面动作。原文只给"这张签能做这件事"，没有给的事就不做：
--   8.9.1 指挥官签 → 只有尚未移动且不属于 MU 的指挥官能移动（是不是指挥官、动没动过由盘面判）
--   8.9.2 重组签   → 只有不在指挥范围且不与敌相邻的单位能移动；8.9.2.1 明令不能突击或冲锋
--   8.9.3 炮兵签   → 只有架设炮兵射击（同时结算），没有移动与突击
--   8.9.4 增援签   → 增援进场移动（8.10.4 说的进场当回合突击/冲锋属于其 MU，不属于本签）
M.ALLOWED = {
    leader = { move = true },
    reorganization = { move = true },
    artillery = { fire = true },
    reinforcement = { move = true },
}

M.ACTION_LABELS = { move = "移动", fire = "射击", assault = "突击", reorganize = "重整" }

-- 图包里当抽取杯的物件名。
M.CUP_NAMES = { "MU判定袋", "MU抽取杯", "抽取杯" }

local function nonempty(value)
    return type(value) == "string" and value ~= ""
end

function M.signOf(name)
    if not nonempty(name) then return nil end
    for _, pair in ipairs(M.NAME_TO_SIGN) do
        if name:find(pair[1], 1, true) then return pair[2] end
    end
    return nil
end

function M.isCup(name)
    if not nonempty(name) then return false end
    for _, cup in ipairs(M.CUP_NAMES) do
        if name:find(cup, 1, true) then return true end
    end
    return false
end

function M.nameOf(sign)
    return M.SIGN_NAMES[sign] or tostring(sign)
end

-- 面板上的一行：抽到哪张签、谁先动、下一步做什么。
function M.describe(chit)
    if type(chit) ~= "table" then return nil end
    local side = chit.side == "FR" and "法军" or (chit.side == "RU" and "俄军" or nil)
    if chit.mu then
        local who = side and (side .. "：") or "先动方未识别（下面点一下）："
        return string.format("机动节：%s抽到 MU 标记——该 MU 的指挥官与所属单位行动（8.4）", who)
    end
    if not chit.sign then return nil end
    local name = M.nameOf(chit.sign)
    local rule = M.SIGN_RULES[chit.sign] or "8.9"
    local who = side and (side .. "先动；") or "先动方未识别（下面点一下）；"
    if chit.sign == "artillery" then
        return string.format("机动节：%s%s——架设且有弹药的炮兵射击，视为同时（通规 %s）", who, name, rule)
    end
    return string.format("机动节：%s%s——按通规 %s 结算，做完点「该签完成」", who, name, rule)
end

-- 当前签是否已经做完（做完就不拦动作了）。
local function finished(chit)
    return chit.done == true
end

-- 盘面动作闸门。state = { chit = <chitState>, phase = <阶段名> }。
-- 三种返回：
--   nil          本签不裁决这个动作（抽到 MU 时就是这种：MU 内单位怎么动归 8.4，别的一律照阶段机）
--   {ok=true}    本签明确放行（例如炮兵签期间的射击，8.9.3 就发生在机动节里）
--   {ok=false}   本签不允许（例如炮兵签期间的移动）
function M.gate(state, kind)
    if type(state) ~= "table" then return nil end
    local chit = state.chit
    if type(chit) ~= "table" or finished(chit) then return nil end
    -- 签只在机动节里结算（5.3.11 / 8.9）；别的阶段上残留的签不裁决动作。
    if state.phase ~= nil and state.phase ~= "movement" then return nil end
    if chit.mu then return nil end
    local sign = chit.sign
    if not sign then return nil end
    local allowed = M.ALLOWED[sign] or {}
    if allowed[kind] then return { ok = true } end
    return {
        ok = false,
        status = "blocked",
        reason = "action_chit_restricts_action",
        sign = sign,
        rule = M.SIGN_RULES[sign],
        message = string.format("%s（通规 %s）期间不能%s；先点「该签完成」再抽下一张",
            M.nameOf(sign), M.SIGN_RULES[sign] or "8.9", M.ACTION_LABELS[kind] or tostring(kind)),
    }
end

return M