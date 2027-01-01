# Cyan Clone · 发布指南

正式版使用 `com.cyan.cyanclone`。Sparkle 从 [固定更新地址](https://github.com/CyanChung/CyanClone/releases/latest/download/appcast.xml) 获取版本信息。v1.31 使用 Build 31，v2.0 使用 Build 46。中间的本地试用版不需要补发。

## 构建和测试

1. 在 `build.sh` 设置版本号和单调递增的内部构建号。核对关于面板日期、README、使用说明和更新说明。不要更换旧版内置的公钥和更新地址。
2. 检查待提交清单。只包含项目源文件、测试、文档、公开资源和依赖。排除本机导出、工作库、日志、签名材料、缓存和真实数据截图。确认提交身份使用公开名和 GitHub noreply 邮箱。
3. 在干净的源码副本中运行正式构建和隔离回归测试。

```sh
./build.sh
zsh Tests/run.sh "Cyan Clone.app"
codesign --verify --deep --strict "Cyan Clone.app"
hdiutil verify Cyan-Clone.dmg
```

`./build.sh --trial` 仅供本机试用。试用版关闭更新，标识为 `com.cyan.cyanclone.trial`。切换到正式版时可手动选择原工作库。

工作库结构变更时，检查目录库和各盘快照的 `application_id` 与 `user_version`。在副本中验证旧版迁移、备份恢复和未来版本保护。大规模合成测试可从 `zsh Tests/storage-scale.sh "$(mktemp -d)" 1` 开始，复用同一目录继续 10 或 80 档。合成库会保留在选择的目录，运行前核对空间。

## 在持有旧密钥的 Mac 上签名

使用同一用户的登录钥匙串。以下命令只读取已有的公钥并核对正式 DMG，再调用 Sparkle 工具签名。遇到缺少密钥或公钥不符，请回到原来的签名环境。不要为旧用户的更新链重新生成密钥。

```sh
./publish_update.sh 2.0 "$(cat RELEASE_NOTES.md)"
```

也可将现成 DMG 的路径作为第三个参数。脚本在独立目录生成更新源，检查应用标识、公钥、版本、下载地址、字节数和附件签名。已有同版本输出时会停止，避免覆盖发布文件。该脚本不联网发布。

## GitHub Release

1. 在确认所有测试通过后，核对远端主分支仍为预期的父提交。把已审核的版本提交推送至项目主分支，标签 `v2.0` 指向同一个提交。保留过去的标签与附件。
2. 在 GitHub 创建 Release 草稿。更新说明取自 [RELEASE_NOTES.md](RELEASE_NOTES.md)。只上传 `release/v2.0/CyanClone-2.0.dmg` 和 `release/v2.0/appcast.xml`。文件名不得有空格，不得在签名后重打包。
3. 从草稿重新下载两个附件，核对与本地输出一致。确认 XML 中的地址为 `https://github.com/CyanChung/CyanClone/releases/download/v2.0/CyanClone-2.0.dmg`。保持草稿直到两项都齐全。
4. 发布为 Latest 正式版。检查固定更新地址、版本化下载链接和 [旧版页面](https://github.com/CyanChung/CyanClone/releases/tag/v1.31)。用独立测试账户验证 v1.31 到 v2.0 的更新与首次工作库迁移。
