# 莫斯科瓦作品包

`manifest.json` 声明作品显示名、通规版本、接口版本、数据路径与打包内容。构建脚本读取它，把 `nightPolicy`、标题模块（`bindings/roster.lua`、`bindings/pending.lua`、`rules/assault.lua`）与选定的表格／单位／地图／剧本／专规文本嵌入 `dist/moscowa/Global.lua`；图片、PDF、原始存档不会进包。

- `displayName` 与 `dataPath` 可配置；`data` 条目按相对 `dataPath` 或仓库根（`tables/db/`、`titles/`）的路径收集，可声明 `omitColumns`／`stripKeys` 做打包精简。
- [作品表](tables/) 和 [规则](rules/) 只描述差异。
- [单位](units/) 与 [图包映射](bindings/) 分开维护；运行时用 `LAB.csv("units/units.csv")`、`LAB.text(...)`、`LAB.json(...)` 等入口读取，不必读外部文件。
- [地图](map/) 使用统一格号，[剧本](scenarios/) 在共享底图上声明差异。

新作品复制目录结构，自定 id、`displayName`、`dataPath`、模块与数据清单，用 `python tools/build.py --title 作品ID` 构建并添加测试，不改通规。