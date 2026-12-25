"""存档静态验收：对 TTS 存档副本做不依赖实机的自洽性检查。

用法：
    python tools/verify_save.py <path-to-save.json> [--tables tables/db] [--dist dist/moscowa/Global.lua]

检查项：
  1. 存档 JSON 可解析、顶层配置完整
  2. Global 脚本 = 构建产物 + 图包私有装配段（LAB.bootConfig）
  3. LuaScriptState 可解析，adapter 无绑定错误
  4. 实例层 GUID 无新增重复（基线见 INSTANCE_GUID_DUP_BASELINE）
  5. 每个物件有可解析的 Transform
  6. 算子图面 URL 非空（Custom_Tile / Custom_Model）
  7. 图包内 PDF 均有可读标题
  8. 表库每张表的 id 都内联进了 Global 脚本
  9. 抽签袋与各类签在位

本工具只做静态自洽性检查，不代替实机验证：格网吸附、拖动、翻面、真实掷骰与读档
均需在 TTS 内完成。详见 docs/验收记录.md。
"""
import json
import os
import sys
import collections

# 原始图包 pack-base.json 自带 4 组实例层 GUID 重复（非本工程引入，登记为已知项）：
#   71eb72 俄军OOC / 袋内无名签；84192c 法军空心方阵 / 延展标记；
#   bd1663 道路纵队 / 疲劳 / 无名签；7d7915 第 2 军堆叠说明 / 袋内无名签。
# 超过这个数就说明注入或复制流程引入了新冲突。
INSTANCE_GUID_DUP_BASELINE = 4

# adapter.positions 记录的是盘面单位落格数；六剧本合计 OOB 单面为 431。
MIN_POSITIONS = 400


class Report:
    def __init__(self):
        self.items = []

    def add(self, ok, label, detail=""):
        self.items.append((bool(ok), label, detail))

    def dump(self):
        width = max(len(l) for _, l, _ in self.items)
        for ok, label, detail in self.items:
            print(("PASS  " if ok else "FAIL  ") + label.ljust(width) + "  " + detail)
        bad = sum(1 for ok, _, _ in self.items if not ok)
        print()
        print("%d/%d 通过" % (len(self.items) - bad, len(self.items)))
        return bad


def as_dict(value):
    if isinstance(value, dict):
        return value
    if isinstance(value, str):
        for parse in (json.loads, _literal):
            try:
                out = parse(value)
                if isinstance(out, dict):
                    return out
            except Exception:
                continue
    return {}


def _literal(text):
    import ast
    return ast.literal_eval(text)


def walk_objects(objects, path="", into_states=False):
    for i, o in enumerate(objects or []):
        if not isinstance(o, dict):
            continue
        here = path + "/" + str(i)
        yield here, o
        for sub in ("ContainedObjects", "ChildObjects"):
            yield from walk_objects(o.get(sub), here + "." + sub[0], into_states)
        if into_states:
            states = o.get("States")
            if isinstance(states, dict):
                for k, v in states.items():
                    yield from walk_objects([v], here + ".States:" + str(k), into_states)


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    save_path = argv[1]
    tables_dir = "tables/db"
    dist_path = os.path.join("dist", "moscowa", "Global.lua")
    for i, a in enumerate(argv):
        if a == "--tables" and i + 1 < len(argv):
            tables_dir = argv[i + 1]
        if a == "--dist" and i + 1 < len(argv):
            dist_path = argv[i + 1]

    r = Report()
    raw = open(save_path, encoding="utf-8").read()
    try:
        d = json.loads(raw)
        r.add(True, "存档 JSON 可解析", "%.2f MB" % (len(raw) / 1048576.0))
    except Exception as exc:
        r.add(False, "存档 JSON 可解析", str(exc))
        return r.dump()

    r.add(bool(d.get("SaveName")), "SaveName 非空", str(d.get("SaveName")))
    od = d.get("ObjectStates") or []
    r.add(len(od) >= 1900, "顶层物件数", str(len(od)))

    # 2. Global 脚本 = dist + 图包私有装配段
    g = d.get("LuaScript") or ""
    r.add(len(g) > 4_000_000, "Global 脚本非空", "%d 字符" % len(g))
    if os.path.isfile(dist_path):
        dist = open(dist_path, encoding="utf-8").read()
        ok = g.startswith(dist)
        tail = g[len(dist):] if ok else ""
        r.add(ok, "Global 脚本以构建产物为前缀",
              "dist %d 字符，追加 %d 字符" % (len(dist), len(tail)))
        r.add("LAB.bootConfig" in tail, "追加段含图包私有装配 bootConfig",
              "rosterState + unitDefs" if "LAB.bootConfig" in tail else "未见 LAB.bootConfig")
    else:
        r.add(True, "Global 脚本以构建产物为前缀", "跳过（无 %s）" % dist_path)

    # 3. LuaScriptState
    st = d.get("LuaScriptState") or ""
    try:
        stj = json.loads(st) if st else {}
        r.add(True, "LuaScriptState 可解析", "%d 键" % len(stj))
    except Exception as exc:
        stj = {}
        r.add(False, "LuaScriptState 可解析", str(exc))
    adapter = stj.get("adapter") or {}
    if adapter:
        issues = adapter.get("bindingIssues") or []
        r.add(not issues, "adapter 无绑定错误", "issues=%d" % len(issues))
        pos = adapter.get("positions") or {}
        r.add(len(pos) >= MIN_POSITIONS, "adapter 落格数",
              "%d 格（OOB 单面 431）" % len(pos))

    # 4/5/6. 遍历物件
    inst_guids = collections.defaultdict(list)
    bad_transform = []
    empty_face = []
    names = collections.Counter()
    pdfs = []
    for path, o in walk_objects(od, into_states=False):
        name = o.get("Name") or "?"
        names[name] += 1
        guid = o.get("GUID")
        if guid:
            inst_guids[guid].append(path + ":" + name)
        if o.get("Transform") is None or not as_dict(o.get("Transform")):
            bad_transform.append(path + ":" + name)
        if name == "Custom_Tile":
            if not (as_dict(o.get("CustomImage")).get("ImageURL") or ""):
                empty_face.append(path + ":" + (o.get("Nickname") or ""))
        elif name == "Custom_Model":
            if not (as_dict(o.get("CustomMesh")).get("DiffuseURL") or ""):
                empty_face.append(path + ":" + (o.get("Nickname") or ""))
        elif name == "Custom_PDF":
            pdfs.append(o)

    dups = {g_: v for g_, v in inst_guids.items() if len(v) > 1}
    r.add(len(dups) <= INSTANCE_GUID_DUP_BASELINE, "实例层 GUID 无新增重复",
          "%d 组（基线 %d，原始图包固有）" % (len(dups), INSTANCE_GUID_DUP_BASELINE))
    r.add(not bad_transform, "每个物件有可解析 Transform", "异常 %d" % len(bad_transform))
    r.add(not empty_face, "算子图面 URL 非空",
          "异常 %d%s" % (len(empty_face), ("：" + "; ".join(empty_face[:3])) if empty_face else ""))

    # 7. PDF 标题
    untitled = [p for p in pdfs if not (p.get("Nickname") or "").strip()]
    r.add(not untitled, "PDF 均有可读标题", "%d/%d" % (len(pdfs) - len(untitled), len(pdfs)))

    # 8. 表库 id 覆盖
    ids = []
    if os.path.isdir(tables_dir):
        for fn in sorted(os.listdir(tables_dir)):
            if fn.endswith(".json"):
                try:
                    ids.append(json.load(open(os.path.join(tables_dir, fn), encoding="utf-8"))["id"])
                except Exception:
                    pass
    if ids:
        missing = [i for i in ids if i not in g]
        r.add(not missing, "表库 id 全部内联进脚本",
              "%d/%d%s" % (len(ids) - len(missing), len(ids),
                           (" 缺：" + ", ".join(missing[:6])) if missing else ""))

    # 9. 抽签链
    bags = names.get("Infinite_Bag", 0) + names.get("Bag", 0)
    r.add(bags >= 20, "抽签袋在位", "%d 个" % bags)
    for token in ("MU", "炮兵", "重组", "重新集结", "增援"):
        n = g.count(token)
        r.add(n > 0, "脚本含「%s」抽签链" % token, "%d 处" % n)

    return r.dump()


if __name__ == "__main__":
    sys.exit(1 if main(sys.argv) else 0)