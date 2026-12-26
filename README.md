# ChatGPT Launcher 附加程序核验目录

这里记录 [ChatGPT Launcher](https://github.com/EthenGod/ChatGPT-Proxy-Launcher) 附加程序的公开核验依据。仓库不分发程序。

**[提交首次审核或更新](CONTRIBUTING.md)　[查看固定构建](catalog.json)　[查看 GitHub 仓库规范](docs/github.md)**

| 核验类型 | 审核什么 | 新版本如何处理 |
| --- | --- | --- |
| 可信程序 | 固定版本的入口、清单、展示文件和依赖 | 精确匹配显示“已验证”。关联经过核实的开源仓库后，其他符合发布规则的正式版显示“发布来源匹配” |
| [可信项目](trusted-projects.json) | 单个程序的仓库、发布者、发布流程、启动规则和真实样本 | 后续符合规则的正式版也显示“已验证”。不代表逐版人工审核 |

[来源目录](github-sources.json)已收录 ChatRoute。首个样本是 [v1.4.0](https://github.com/EthenGod/ChatGPT-Proxy-Launcher/releases/tag/v1.4.0) 内的 ChatRoute 0.4.0。**v1.4.0 配置器发布时尚未内置这条规则**，因此仍显示“已适配”。只有内置该规则的后续构建才能在线核对。核验不会自动安装或更新程序。

[签名发行索引](docs/release-index.md)可为独立程序和套件内的程序提供相同的核验依据。按正式发布和已批准的撤销更新，没有变更时无需续签。当前尚未启用。

程序需要在配置器中修改设置时，请同时提交[设置审核规则](docs/settings.md)。只提交公开定义，不上传本机设置。

## 该提哪种 PR

第一次加入选“首次审核”。改介绍或纠正链接选“更新信息”。固定版本换了文件选“更新构建”。更换仓库、核验类型、依赖范围或权限选“变更来源或权限”。需要下架、恢复或修改规范时，见[分类与材料](CONTRIBUTING.md#选一类-pr)。

## 自己核对固定构建

以 ChatRoute 为例。打开附加程序所在的文件夹，在 PowerShell 运行以下命令。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\ChatRoute.exe, .\sdk\WinDivert.dll, .\companion.ui.json |
    Format-List Path, Hash
```

依次对照 `entrySha256`、`files` 和 `displaySha256`。忽略十六进制字母的大小写。即使名称和版本一样，重新编译后也可能得到不同的值。遇到不一致，请先核对下载来源。

配置器还会核对启动清单。它使用随版本内置的目录快照。在支持验证的配置器中，点程序详情里的“验证记录”，即可查看该版本使用的目录。也可以从对应版本源码中的 `src/VerifiedPrograms.json` 查看 `commit` 字段。参见[首份快照](https://github.com/EthenGod/ChatGPT-Proxy-Launcher/blob/8f48d90e6c75e19f200eb711bb9cbc61123d3923/src/VerifiedPrograms.json)。目录更新或撤销后，旧配置器仍使用原快照。

请从可信来源获取配置器。固定构建使用本地快照。GitHub 来源还要核对对应的不可变正式版和当前授权。目录可撤销已有来源，无法给旧配置器增加新来源。核验结果只说明指定文件在检查时匹配，不保证安全、兼容或运行成功。

发现异常可在[这里反馈](https://github.com/EthenGod/ChatGPT-Launcher-Verified-Programs/issues)。请提供 ID、版本和校验值，隐去个人信息。
