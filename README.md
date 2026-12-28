# 右键助手（Mac）

访达右键增强工具，功能参考「超级右键 iRightMouse」，代码、图标、模板全部自制，没有使用它的代码和素材，与原作者没有任何关系。需要 macOS 26 以上、Apple 芯片。

可以和截图工具「快截」联动：右键图片直接贴图、识别、翻译，或把截图存到当前文件夹。没装快截时这几项自动隐藏。

- 构建：`./build.sh`（只需命令行工具），产物 `build.noindex/右键助手.app`
- 测试：`python3 tools/test.py`（需要 Pillow）
- 启用：打开 app →「权限与关于」→「打开扩展设置」→ 勾选「右键助手」

## 结构
- `Shared/Model.swift`：配置、菜单内容（扩展和主程序共用）
- `Ext/`：访达扩展，只画菜单，把点击写成请求文件
- `App/`：主程序，执行请求；设置界面；备用触发方式；文字服务
- `vendor/`：第三方程序 7zz（LGPL 2.1+，含 unRAR 限制）、libwebp（BSD），许可全文在 `vendor/Licenses/`，不适用本项目自己的许可证
- 设置和请求目录：`~/Library/Application Support/RightClickHelper`

## 注意
- 本机临时签名，重新构建后系统可能要求重新授权（辅助功能、文件夹访问）。
- 没有复刻：付费/注册、广告位、检查更新、多语言（只有中文）。「同步配置」改为导出/导入设置文件。

## 许可证

Copyright (C) 2026 sakuchen203-cell

本项目以 [GPL-3.0](LICENSE) 开源：可以自由使用、修改和分发，但发布修改版时必须同样以 GPL-3.0 开源。按现状提供，不作任何担保。

`vendor/` 里的第三方程序各自适用自己的许可证，见 `vendor/Licenses/`。
