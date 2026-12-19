# 莫斯科瓦作品包

manifest.json 声明通规版本、接口版本与夜间差异入口。当前仅 rules/night.lua 进入构建；units/ 与 bindings/ 已有数据与用例，待接入层确定调用点后再挂进构建。其余各目录是协作边界，数据结构须与消费模块一起确认。

- [作品表](tables/) 和 [规则](rules/) 只描述差异。
- [单位](units/) 与 [图包映射](bindings/) 分开维护。
- [地图](map/) 使用统一格号，[剧本](scenarios/) 在共享底图上声明差异。

新作品复制目录结构，自定 id 和规则入口。用 python tools/build.py --title 作品ID 构建并添加测试，不改通规。
