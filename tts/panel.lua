-- TTS 反应提示的 XML 面板与回调分发（T17、T18、T20）。
-- 纯 Lua：render() 产出 TTS XML 字符串与按钮表，由 tts/global.lua 的适配器交给界面；
-- 测试与离线验证用 dispatch() 模拟回调（option／supply／ack）。
-- 约定：回调名固定为 labPanelClick；按钮 value 编码为「行动编号|动词:参数」。
local M = {}

M.CALLBACK = "labPanelClick"

-- TTS 的模式匹配会把“格”的低字节当成 "<"。逐个比较原字符，
-- 只转义 XML 保留字符，不改变按钮显示文字。
local entities = { ["&"]="&amp;", ["<"]="&lt;", [">"]="&gt;", ['"']="&quot;", ["'"]="&apos;" }
local function escape(value)
    local s = tostring(value)
    local out, start = {}, 1
    for i=1,#s do
        local entity = entities[s:sub(i,i)]
        if entity then
            out[#out+1] = s:sub(start,i-1) .. entity
            start = i+1
        end
    end
    if start == 1 then return s end
    return table.concat(out) .. s:sub(start)
end

local function fail(reason)
    return { ok = false, reason = reason }
end

local function describeViolation(v)
    if v.kind == "over_mp" then
        return string.format("移动力越界：超支 %d MP（剩余 %d，拟花 %d）· 规则 %s",
            v.difference, v.limit, v.requested, tostring(v.rule))
    end
    return string.format("堆叠越界：超出 %d 点（上限 %d，将有 %d）· 规则 %s",
        v.difference, v.limit, v.requested, tostring(v.rule))
end

-- Text 必须给固定高度：VerticalLayout 里不给高度的 Text 会占满布局，
-- 把下面的按钮压成几像素高的细条（实机上表现为"按钮文字看不见"）。
-- 但高度写死又会在长句上截断（例如"移动力越界：超支 2 MP（剩余 3，拟花 5）· 规则 12.4.1"
-- 这类 30+ 字），所以按字节数估行数再算高度：440 宽、字号 16 时一行约 20 个汉字（60 字节）。
local BYTES_PER_LINE = 60

local function wrappedLines(text)
    local total = 0
    for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
        total = total + math.max(1, math.ceil(#line / BYTES_PER_LINE))
    end
    return math.max(1, total)
end

local function textLine(id, body, color, height)
    local colorValue = color
    if colorValue == nil or colorValue == "" then
        colorValue = "#F0E6D0"
    end
    local colorAttr = string.format(' color="%s"', escape(colorValue))
    return string.format(
        '<Text id="%s" fontSize="16" height="%d" alignment="MiddleLeft"%s>%s</Text>',
        id, tonumber(height) or 24, colorAttr, escape(body))
end

-- TTS 的 Button 一旦有 value 就显示 value、内联文本与 text 属性都会被盖掉（实机验证），
-- 所以 value 放给人看的标签、动作编码改由 id 承载，点回时再按 id 查表还原。
local function buttonXml(index, value, label, ink)
    if not ink or ink == "" then ink = M.BUTTON_INK or "#F0E6D0" end
    local colorAttr = string.format(' color="%s"', escape(ink))
    return string.format(
        '<Button id="labBtn%d" onClick="%s" value="%s" width="400" height="40" fontSize="16"%s>%s</Button>',
        index, M.CALLBACK, escape(label), colorAttr, escape(label))
end

-- result: {kind="choice"|"missing"|"done", actionId, side, step, ...}
-- opts: {color=强调色（作答方分色）, background=面板底色, panelId=面板 id}
function M.render(result, opts)
    assert(type(result) == "table", "result required")
    opts = type(opts) == "table" and opts or {}
    local accent = opts.color or opts.sideColor
    if not accent and type(opts.colors) == "table" then
        accent = opts.colors[result.side]
    end
    local panelId = opts.panelId or "labPanel"
    local background = opts.background or "#1E1E1E"
    local actionId = result.actionId or ""
    -- 阶段条不是"行动"，标题别写成"行动 turn · 步骤 …"。
    local title
    if result.kind == "status" then
        title = result.title or "回合流程"
    else
        title = string.format("行动 %s · 步骤 %s · 作答方 %s",
            tostring(actionId), tostring(result.step), tostring(result.side))
    end
    local buttons = {}
    local body
    if result.kind == "status" then
        body = tostring(result.text or "")
        for _, button in ipairs(result.buttons or {}) do
            buttons[#buttons + 1] = button
        end
    elseif result.kind == "missing" then
        local names = {}
        for _, item in ipairs(result.missing or {}) do
            local key = type(item) == "table" and item.key or item
            local label = type(item) == "table" and (item.label or item.key) or item
            names[#names + 1] = label
            buttons[#buttons + 1] = { kind = "supply", value = key, label = "补录 " .. label }
        end
        body = "缺少数据，不推断：" .. table.concat(names, "、")
    elseif result.kind == "choice" then
        if result.violation then
            body = describeViolation(result.violation)
        else
            body = "请选择："
        end
        for _, option in ipairs(result.options or {}) do
            local id = type(option) == "table" and option.id or option
            local label = type(option) == "table" and (option.label or option.id) or option
            buttons[#buttons + 1] = { kind = "option", value = id, label = label }
        end
    elseif result.kind == "done" then
        local parts = { "已完成" }
        if result.decision then
            parts[#parts + 1] = "选择 " .. tostring(result.decision)
        end
        if result.roll then
            parts[#parts + 1] = "骰点 " .. tostring(result.roll)
        end
        if result.ammo and result.ammo.locked then
            parts[#parts + 1] = "已扣弹 " .. tostring(result.ammo.spent)
        end
        if result.reason then
            parts[#parts + 1] = "原因 " .. tostring(result.reason)
        end
        body = table.concat(parts, " · ")
        buttons[#buttons + 1] = { kind = "ack", value = "ack", label = "知道了" }
    else
        error("unknown result kind " .. tostring(result.kind))
    end

    -- 高度自己算一遍：长正文/长 notes/按钮变多都能装下；调用方给了更大的 panel_height 就取大的。
    local titleHeight = math.max(52, 22 + 20 * wrappedLines(title))
    local bodyHeight = math.max(40, 20 + 20 * wrappedLines(body))
    local notesHeight = 0
    for _, note in ipairs(result.notes or {}) do
        notesHeight = notesHeight + math.max(24, 20 + 20 * wrappedLines(note))
    end
    local reactionRows = 0
    if opts.reaction ~= nil then
        reactionRows = 1 + #((opts.reaction or {}).buttons or {})
    end
    local inputHeight = 0
    -- 计分页这类常驻页也要输入框：由调用方用 result.input = true 显式要，不靠 kind 猜。
    if result.input == true or result.kind == "missing"
        or (result.kind == "choice" and result.violation) then
        inputHeight = 40
    end
    -- 按钮 40 高、上下 padding 各 10，VerticalLayout 的 spacing 是 8：元素之间的间距单独算，
    -- 不能摊进按钮高度里（摊进去就等于每条少算 8，按钮一多最后一行就贴到 padding 下沿）。
    local elementCount = 2 + #(result.notes or {}) + #buttons + reactionRows
        + (inputHeight > 0 and 1 or 0)
    local computedHeight = 20 + titleHeight + bodyHeight + notesHeight + inputHeight
        + (#buttons + reactionRows) * 40 + 8 * math.max(0, elementCount - 1)
    local panelHeight = math.max(tonumber(result.panel_height) or 0, computedHeight)

    local xml = {
        string.format('<Panel id="%s" active="true" rectAlignment="LowerLeft" width="440" height="%d" color="%s">',
            escape(panelId), panelHeight, escape(background)),
        '<VerticalLayout childForceExpandWidth="true" childControlHeight="true" spacing="8" padding="10">',
        textLine("labTitle", title, accent, titleHeight),
        textLine("labBody", body, nil, bodyHeight),
    }
    if inputHeight > 0 then
        xml[#xml + 1] = '<InputField id="labInput" width="380" height="32" fontSize="14" />'
    end
    -- 附加说明行（如本轮由哪位炮兵将领协调、加成为多少），不改变按钮与作答语义。
    for index, note in ipairs(result.notes or {}) do
        xml[#xml + 1] = textLine("labNote" .. tostring(index), note, nil,
            math.max(24, 20 + 20 * wrappedLines(note)))
    end
    -- 机会射击窗口的操作条：点亮盘面上的炮、点炮即指定、确认或取消。
    local buttonData = {}
    local function emit(value, label)
        local index = #buttonData + 1
        buttonData[index] = { id = "labBtn" .. tostring(index), value = value, label = label }
        xml[#xml + 1] = buttonXml(index, value, label, accent)
    end
    if opts.reaction ~= nil then
        local controls = opts.reaction
        xml[#xml + 1] = textLine("labReaction", controls.text
            or "机会射击：盘面上点亮的炮点一下即指定，点完按确认开火；一门不点即放弃")
        for _, control in ipairs(controls.buttons or {}) do
            emit(control.value, control.label)
        end
    end

    for _, button in ipairs(buttons) do
        -- 阶段条这类常驻控件自带完整编码（"turn|advance"），不再拼行动前缀。
        local value = button.value
        if not (type(value) == "string" and value:find("|", 1, true)) then
            value = actionId .. "|" .. button.kind .. ":" .. tostring(button.value)
        end
        emit(value, button.label)
    end
    xml[#xml + 1] = '</VerticalLayout>'
    xml[#xml + 1] = '</Panel>'

    return {
        xml = table.concat(xml),
        buttons = buttons,
        buttonData = buttonData,
        callback = M.CALLBACK,
        actionId = actionId,
        side = result.side,
        color = accent,
        panelId = panelId,
    }
end

local function splitValue(raw)
    raw = tostring(raw or "")
    local bar = raw:find("|", 1, true)
    if not bar then
        return nil
    end
    local actionId = raw:sub(1, bar - 1)
    local tail = raw:sub(bar + 1)
    local colon = tail:find(":", 1, true)
    if not colon then
        return actionId, tail, nil
    end
    return actionId, tail:sub(1, colon - 1), tail:sub(colon + 1)
end

-- 模拟回调：event = {name="labPanelClick", value="行动编号|动词:参数", side=作答方, answer=补录值, reason=覆盖原因}
-- action 为 session.newAction 或 session.violation 的记录；session 为 tts/session.lua。
function M.dispatch(action, event, session)
    if type(action) ~= "table" or type(event) ~= "table" then
        return fail("callback event required")
    end
    if event.name ~= M.CALLBACK then
        return fail("unknown callback " .. tostring(event.name))
    end
    local actionId, kind, value = splitValue(event.value)
    if not actionId or not kind then
        return fail("malformed callback value " .. tostring(event.value))
    end
    if actionId ~= action.id then
        return fail("stale action id " .. tostring(actionId))
    end
    local isViolation = action.kind == "over_mp" or action.kind == "over_stack"
    if kind == "option" then
        if isViolation then
            local res = session.answerViolation(action, value, event.side, { reason = event.reason })
            if res.ok then
                res.result = session.violationResult(action)
            end
            return res
        end
        local res = session.choose(action, value, event.side)
        if res.ok then
            res.result = session.result(action)
        end
        return res
    elseif kind == "supply" then
        local res = session.supply(action, value, event.answer)
        if res.ok then
            res.result = session.result(action)
        end
        return res
    elseif kind == "ack" then
        if event.side ~= nil and event.side ~= action.side then
            return fail("wrong answering side " .. tostring(event.side))
        end
        action.ack = true
        local result = isViolation and session.violationResult(action) or session.result(action)
        return { ok = true, ack = true, actionId = action.id, result = result }
    end
    return fail("unknown callback verb " .. tostring(kind))
end

return M
