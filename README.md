# 右键助手（Mac）

访达右键增强工具，功能对照「超级右键 iRightMouse 2.4.7」，代码、图标、模板全部自制，只供自己使用。

- 构建：`./build.sh`（只需命令行工具），产物 `build.noindex/右键助手.app`
- 测试：`python3 tools/test.py`（需要 Pillow）
- 启用：打开 app →「权限与关于」→「打开扩展设置」→ 勾选「右键助手」

## 结构
- `Shared/Model.swift`：配置、菜单内容（扩展和主程序共用）
- `Ext/`：访达扩展，只画菜单，把点击写成请求文件
- `App/`：主程序，执行请求；设置界面；备用触发方式；文字服务
- `vendor/`：7zz（LGPL）、libwebp（BSD）
- 设置和请求目录：`~/Library/Application Support/RightClickHelper`

## 注意
- 本机临时签名，重新构建后系统可能要求重新授权（辅助功能、文件夹访问）。
- 没有复刻：付费/注册、广告位、检查更新、多语言（只有中文）。「同步配置」改为导出/导入设置文件。
