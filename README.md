# ChatGPT Launcher 附加程序核验目录

这里记录 [ChatGPT Launcher](https://github.com/EthenGod/ChatGPT-Proxy-Launcher) 附加程序的公开核验依据。仓库不分发程序。

**[提交首次审核或更新](CONTRIBUTING.md)　[查看固定构建](catalog.json)　[查看 GitHub 仓库规范](docs/github.md)**

| 核验类型 | 审核什么 | 新版本如何处理 |
| --- | --- | --- |
| 固定构建 | 特定版本的 EXE、清单、展示文件和依赖 | 换构建后重新提 PR。现有配置器使用此方式 |
| GitHub 仓库 | 发布者、仓库身份、发布规则和首个样本 | 下一阶段接入后，符合原规则的新正式版无需重复提 PR |

**GitHub 仓库类型目前只定义规范。** [来源目录](github-sources.json)暂为空。示例不会参与核验。已安装的配置器不会联网获取最新构建，也不会自动安装更新。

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

请从可信来源获取配置器。日常核验不联网，修改本仓库的最新内容不会直接改变已安装配置器的判断。验证只说明检查时指定文件和清单相符，不能保证安全、兼容或运行成功。

发现异常可在[这里反馈](https://github.com/EthenGod/ChatGPT-Launcher-Verified-Programs/issues)。请提供 ID、版本和校验值，隐去个人信息。
