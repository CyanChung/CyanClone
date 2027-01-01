# Cyan Clone · 隐私与安全

## 本机索引

- 扫描只读取目录和元数据，不复制文件内容。目录、文件名、大小、修改时间、卷信息和扫描历史保存在用户选择的 `.cclibrary` 中。通过「文件 → 在 Finder 中显示工作库」可查看位置。
- 正式版在 `~/Library/Application Support/Cyan Clone/` 记录工作库位置。迁移时旧的 `index.json` 和可用的备份留在原处。试用版另用 `Cyan Clone Trial` 目录。
- 备份、导入和导出会在所选位置写入文件。将工作库放在同步文件夹时，该文件夹所属的同步服务可能复制它。
- `.cyan` 数据包可以包含电脑名称、盘名、路径、设备型号和序列号。清单、工作库和截图也可能显示项目名称与路径。请仅向可信接收方分享，公开反馈请用模拟数据。

## 更新

正式版用 Sparkle 访问 GitHub 上的 [更新源](https://github.com/CyanChung/CyanClone/releases/latest/download/appcast.xml) 和更新包。扫描索引不随更新上传。更新日志位于 `~/Library/Logs/Cyan Clone Updates.log`，分享前请检查并移除个人信息。

Sparkle 使用应用内置的 `SUPublicEDKey` 核对更新包。签名位于 `appcast.xml` 中对应附件的 `sparkle:edSignature` 属性。发布人负责保管钥匙串中的原私钥及 GitHub 写入凭据。请勿把它们导出到仓库、日志、反馈页面或发布附件。

## 首次安装

当前应用采用 ad hoc 本地代码签名，未使用 Apple Developer ID 签名或公证。首次安装时 macOS 可能显示提示。请从 [项目正式发行页](https://github.com/CyanChung/CyanClone/releases) 获取安装包并核对文件名及校验值。Sparkle 更新包验签与 Apple 公证是两项独立检查。

## 反馈

[GitHub Issues](https://github.com/CyanChung/CyanClone/issues) 公开可见。仅提供版本号、系统版本和可复现问题的示例。不要附上个人索引、完整日志或私钥。
