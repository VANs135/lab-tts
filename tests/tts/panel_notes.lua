-- 面板附加说明行：18.5.1 的炮兵将领（协调者与印面加成）要显示在射击面板上，
-- 但不改变按钮与作答语义。
local panel=dofile("tts/panel.lua")
local rendered=panel.render({kind="choice",actionId="fire-x",side="FR",step="fire",
    options={"fire","cancel"},notes={"炮兵将领：德鲁奥 +4"}})
assert(rendered.xml:find("炮兵将领：德鲁奥 +4",1,true),"leader note is rendered on the panel")
assert(rendered.xml:find("labNote1",1,true),"note line has its own id")
assert(#rendered.buttons==2,"notes do not add or remove buttons")
assert(rendered.buttons[1].value=="fire" and rendered.buttons[1].kind=="option","buttons keep option id and kind")
assert(rendered.xml:find("|option:fire",1,true),"option button still encodes as <actionId>|option:<id>")

local plain=panel.render({kind="choice",actionId="fire-y",side="FR",step="fire",options={"fire","cancel"}})
assert(not plain.xml:find("labNote1",1,true),"no note line without notes")

print("PASS fire panel notes: leader line rendered alongside unchanged options")