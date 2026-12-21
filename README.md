# ChatGPT Launcher 已验证附加程序

这里是 [ChatGPT Launcher](https://github.com/EthenGod/ChatGPT-Proxy-Launcher) 的公开核对目录。只收录审查过的特定构建。当前收录 [ChatRoute 0.3.0](https://github.com/EthenGod/ChatGPT-Proxy-Launcher/tree/0d91104c2a7434ce57a9c2497fa6cb4376239d2a/extensions/chatroute)。请在 [catalog.json](catalog.json) 查看开发者、项目、版本和文件的 SHA-256。

## 自己核对

打开附加程序所在的文件夹，在 PowerShell 运行以下命令。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\ChatRoute.exe, .\sdk\WinDivert.dll, .\companion.ui.json |
    Format-List Path, Hash
```

依次对照 `entrySha256`、`files` 和 `displaySha256`。忽略十六进制字母的大小写。即使名称和版本一样，重新编译后也可能得到不同的值。遇到不一致，请先核对下载来源。

配置器还会核对启动清单。它使用随版本内置的目录快照。在支持验证的配置器中，点程序详情里的“验证记录”，即可查看该版本使用的目录。也可以从对应版本源码中的 `src/VerifiedPrograms.json` 查看 `commit` 字段。参见[首份快照](https://github.com/EthenGod/ChatGPT-Proxy-Launcher/blob/8f48d90e6c75e19f200eb711bb9cbc61123d3923/src/VerifiedPrograms.json)。目录更新或撤销后，旧配置器仍使用原快照。

请从可信来源获取配置器。日常核验不联网，修改本仓库的最新内容不会直接改变已安装配置器的判断。验证只说明检查时指定文件和清单相符，不能保证安全、兼容或运行成功。

## 维护规则

1. 通过拉取请求提交项目主页、开发者、源码提交、构建来源和校验值。不要上传程序、用户配置、路径或日志。
2. 维护者独立核对来源、原生 EXE、依赖库、展示文件和链式启动行为。清单必须使用协议 v1。一个 ID 和版本仅保留一条记录。不同构建须重新审核。
3. `manifestSha256` 对应启动器 `automation::WriteJson` 输出的 UTF-8 字节。对象按键排序，无缩进，末尾一个 LF。仅 ChatRoute 的三个端口和提权开关在校验类型及范围后还原为源码示例值。其余清单字段必须一致。注册覆盖只允许 `enabled`。
4. 依赖路径使用包内相对路径和正斜杠。图标使用内置图标。文件最多 8 MiB，额外依赖最多 8 个。核验时只使用本地普通文件，避免硬链接、目录联接和云端占位文件。
5. 更新或撤销记录后，通知启动器维护者复核完整提交号和原始文件。预期摘要由启动器项目独立维护，不能从待验的网络响应中自动获取。校验不通过时保留原快照，查明原因后再发布。

发现异常可在[这里反馈](https://github.com/EthenGod/ChatGPT-Launcher-Verified-Programs/issues)。请提供 ID、版本和校验值，隐去个人信息。
