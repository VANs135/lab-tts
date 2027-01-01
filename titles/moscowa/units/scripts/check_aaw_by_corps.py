# -*- coding: utf-8 -*-
"""按「军(corpsGroup)×口径」对账：弹药车枚数 vs 该军炮兵单位数。
弹药车为编制内通用标记（大编制），不绑定具体炮兵单位；份数不足复制同图即可，不算缺件；本脚本只清算份数出入。

口径与对账口径（2026-12-30 A07/Issue #215；2027-01-01 用户口径更正）：按通规 5.1.6，
印面右上角最大射程就是 AAW 弹药口径，因此下面的 `cal` 取 `units.maxRange`（8/9/12）即规则口径，
用于同国籍、同口径的通用弹药车配对；弹药车是编制内通用标记（大编制），不绑定具体炮兵单位。
本脚本只清点军×口径份数出入，不要求源表另设逐枚口径/步骑/弹药列。详见
titles/moscowa/units/炮兵口径与弹药绑定核对.md。"""
import csv, os, collections

UNITS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
own = list(csv.DictReader(open(os.path.join(UNITS, '归属派生.csv'), encoding='utf-8-sig')))
lib = list(csv.DictReader(open(os.path.join(UNITS, 'markers', '标记库.csv'), encoding='utf-8-sig')))
cal = {}
for r in csv.DictReader(open(os.path.join(UNITS, 'units.csv'), encoding='utf-8-sig')):
    if r.get('kind') == '炮兵' and (r.get('maxRange') or '').strip().isdigit():
        cal[r['unitId']] = int(r['maxRange'])


def norm(c):
    """法方骑兵军 IC/IIC/IIIC/IVC 统一成印面写法 Ic/IIc/IIIc/IVc。"""
    c = (c or '').strip()
    if len(c) >= 2 and c.upper() == c and c[:-1] in ('I', 'II', 'III', 'IV') and c[-1] == 'C':
        return c[:-1] + 'c'
    return c


CORPS_MARKS = {'I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'Ic', 'IIc', 'IIIc', 'IVc',
               'IC', 'IIC', 'IIIC', 'IVC', 'JG', 'VG', 'GA', 'GC', '1W', '2W'}


def corps_of(r):
    """近卫各军（JG/VG/GA/GC）的 corpsGroup 统一写成「近卫」，需回退到 divisionMark 才分得开。"""
    cg = norm(r['corpsGroup'])
    dm = norm(r['divisionMark'])
    return dm if dm in CORPS_MARKS else cg


art = collections.Counter()
for r in own:
    if r['kind'] != '炮兵':
        continue
    art[(r['side'], corps_of(r), cal.get(r['unitId']))] += 1

aaw = collections.Counter()
missing = []
for r in lib:
    if r['类别'] != '弹药车':
        continue
    if not r['图案文件'].strip():
        missing.append(r)
        continue
    _, rest = r['原文'].split(' ', 1)
    corps, cali = rest.split('/')
    aaw[('FR' if r['阵营'] == '法' else 'RU', norm(corps), int(cali))] += int(r['游戏内枚数'])

print('=== 军×口径 明细（只列不等的）')
bad = []
for k in sorted(set(art) | set(aaw), key=lambda x: (x[0], x[1], str(x[2]))):
    a, s = art.get(k, 0), aaw.get(k, 0)
    if a != s:
        bad.append((k, a, s))
        flag = '弹药车少 %d' % (a - s) if s < a else '弹药车多 %d' % (s - a)
        print(f'  {k[0]} 军={k[1]:5s} 口径={k[2]}  炮兵={a}  弹药车={s}   ← {flag}')

print('\n=== 按军汇总')
A, S = collections.Counter(), collections.Counter()
for k in art:
    A[k[:2]] += art[k]
for k in aaw:
    S[k[:2]] += aaw[k]
for k in sorted(set(A) | set(S)):
    if A[k] != S[k]:
        print(f'  {k[0]} 军={k[1]:5s} 炮兵={A[k]:2d} 弹药车={S[k]:2d}  差 {S[k]-A[k]:+d}')

print('\n合计 炮兵', sum(art.values()), ' 可用弹药车', sum(aaw.values()))
print('不匹配的军×口径组', len(bad))
print('缺图/未计入的 AAW 登记：', [(r['markerId'], r['原文'], r['中文名']) for r in missing] or '无')
print('注：AAW为编制内通用算子，份数不足直接复制同图；法 IV 8磅已按法 IV 9磅版式生成补图，')
print('    俄 1W/9磅已复制 m024 同图补足第4枚；法 IV/9磅比9磅炮兵多1枚，为图包内实体备件。')
