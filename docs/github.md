# GitHub 仓库核验规范 v1

配置器先检查内置的来源规则，再联网核对本机文件是否匹配指定仓库的对应的不可变正式版。来源匹配不代表维护者逐版审查过代码，也不证明程序安全或可用。

## 两种授信对象

- 可信程序按固定构建离线核对。要标明其他版本的发布来源，须独立核实公开源码、发布者、仓库、程序 ID 和真实构建，登记来源规则。程序自报的网址不授信。
- 可信项目另审发布流程。按[贡献指南](../CONTRIBUTING.md)把同一条完整规则列入 [项目目录](../trusted-projects.json)，沿用来源 Schema。配置器独立固定来源与项目快照，并核对在线目录。符合范围的后续正式版显示“已验证”，详情注明按项目核验。同仓其他组件不继承。普通来源不会自动升级。
- 项目授权撤销或不一致时停用该项目证明。仅登记来源且没有可信程序或项目依据时，不显示核验标记。程序设置和提权仍需各自审核。

## 开发者如何选择

| 发布方式 | 使用规则 | 上游每次发布要做什么 |
| --- | --- | --- |
| 每个文件都是独立的 Release 附件 | `assets` | 保持文件名规则，上传 EXE、两份清单和所有依赖 |
| 使用 ZIP、安装包或多个程序共用一次发布 | `manifest` | 随正式版上传一份小型的[构建清单](../examples/timer.build.json) |
| 只有分支、临时构建或可替换的发布文件 | [固定构建](../CONTRIBUTING.md#固定构建的字段) | 提交可独立复核的精确摘要 |

两种 GitHub 规则都要求[不可变发布](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)。先创建草稿，附上文件，再发布。若尚未启用不可变发布，可继续提交固定构建。不要以分支头、下载链接、Release 正文或最新一次 Actions 运行作为核验依据。

## 初次申请

查看[来源字段定义](../schemas/github-sources.schema.json)。复制[示例](../examples/github-sources.json)中适用的一条，换成自己的真实信息，添加到 [github-sources.json](../github-sources.json) 的 `sources`。按[贡献指南](../CONTRIBUTING.md)提交首次审核。示例中的仓库、数字 ID 和摘要均为占位值。

| 字段 | 要求 |
| --- | --- |
| `type` | 固定为 `github`。不要在旧的固定构建目录里增加这个字段 |
| `id`、`name`、`developer` | 与协议 v1 启动清单中的 ID、名称和展示文件中的开发者对应。每个 ID 最多一条 GitHub 来源 |
| `repository` | 公开仓库完整名 `owner/repo`。不填网址、分支或令牌 |
| `repositoryId`、`ownerId` | 从 [GitHub 仓库接口](https://docs.github.com/en/rest/repos/repos#get-a-repository)的 `id` 和 `owner.id` 读取。审核者独立确认 |
| `minimumVersion` | 首个审核样本的程序版本，也是接受的最低程序版本，如 `1.2.0`。三段数字各为 0 至 2147483647，不带多余前导零，按数字逐段比较 |
| `entry`、`dependencies` | 包根目录的 EXE 文件名和完整依赖路径列表。无依赖填 `[]`。不得用通配符或包外路径 |
| `launchPolicySha256` | 首个样本的规范化启动清单摘要。按下文核对，防止未审核的启动参数变化自动通过 |
| `release` | 仅选下述一种方法。改方法、文件集合、附件名规则或最低版本，须重新提 PR |

首个样本须能核对到具体发布、源码提交和本机文件。审核发布权限、发布流程和程序权限。维护者确认后，后续版本只改程序版本、构建内容及相应摘要时，无需向目录逐版提交。发布主体、权限或信任范围变化必须重新审核。上游账号或发布流程被接管时，后来发布的新版本也可能有风险。

### 哪些变动需要再审

对通过协议校验的启动清单取副本，把顶层 `version` 还原为 `minimumVersion`，再按[固定构建的规则](../CONTRIBUTING.md#固定构建的字段)规范化并计算 `launchPolicySha256`。这一项由审核者固定，不能从新发布的附件中读取。核对实际构建的 `manifestSha256` 时仍使用实际版本。

只升级版本不改变这份规则。改启动参数、工作目录、依赖声明、就绪或重试方式等会导致不匹配，需重新审核。仅此检查无法识别 EXE 内部的行为变化，发布者仍须主动申报新增权限。

## 逐文件核对 assets

`release.tagTemplate` 必须包含一个 `{version}`。把本机清单中的三段版本代入后，整个标签必须相同。如 `v{version}` 对应 `v1.2.0`。

`release.assets` 的键是本机包内路径，值是 Release 附件名，可包含一次 `{version}`。键必须恰好覆盖 `entry`、`companion.json`、`companion.ui.json` 和所有 `dependencies`。每次核验都按实际版本展开，展开后的名称不得重复，且每个名称只能对应一个附件。逐一对照 GitHub 返回的文件大小和原始字节 SHA-256，无需下载程序。

这种方式核对启动清单的**原始字节**。即使只改了缩进也不匹配。需要支持既有的清单规范化规则时，选择 `manifest`。

## 通过构建清单核对 manifest

`release.asset` 是固定的 JSON 附件名，如 `timer.build.json`。发布者在构建完成后生成该文件，作为同一个不可变 Release 的独立附件上传。目录只记录名称。不要把每版的构建清单提交到目录。

1. 用[附件元数据](https://docs.github.com/en/rest/releases/assets#get-a-release-asset)中的大小和 `digest` 核对清单的完整原始字节。只取这份小文件，最多 60000 字节。通过后才解析 [v1 清单](../schemas/github-build.schema.json)。
2. `repositoryId` 和 `id` 必须属于已审核来源。`tag` 必须与这次 Release 的标签完全一致。`sourceCommit` 必须等于标签最终指向的 40 位完整提交号。不能用分支名或 `target_commitish` 代替。
3. `version` 必须对应本机程序版本。一个仓库可以统一发布多个程序。例如发布标签为 `suite-v5.1.0` 时，里面的计时器版本可以是 `2.1.0`。
4. `entry` 和 `files` 的路径集合须与来源记录一致。按[固定构建的摘要规则](../CONTRIBUTING.md#固定构建的字段)核对 `entrySha256`、`manifestSha256`、`displaySha256` 和每个依赖。ZIP 或安装包的摘要不能替代解包后的文件摘要。

## ChatRoute 如何迁移

ChatRoute 随配置器分发，配置器写入本机代理端口和提权选项。使用 `manifest` 可以核对实际解包文件，同时沿用已有的配置规范化规则。

1. 保留已收录的 `0.3.0` 固定构建。新构建使用更高的三段程序版本。首次迁移按“变更来源或权限”一次性审核发布仓库、启动规则及真实的不可变发布样本。在样本就绪前，不添加正式来源。
2. 建议在启动器打包时，从本次实际内嵌的 `ChatRoute.exe`、`sdk/WinDivert.dll`、启动清单和展示文件生成 `chatroute.build.json`，随同一正式版发布。记录发布标签对应的源码提交。不得把配置器 EXE、源码 ZIP 或其他批次的摘要当作组件摘要。
3. 若组件文件或摘要变化，升级 **ChatRoute 自身** 的版本。若只升级启动器并复用同一组件，可使用新标签和提交号再次附上相同版本的组件摘要。判定同版本是否换包，应比较组件文件与清单摘要，不比较发布标签或整份构建清单的字节。
4. 后续符合原规则的版本无需再提目录 PR。启用开关、提权确认和链式启动就绪检查保持独立。来源核验不能授权执行或提升权限。

## 核验顺序

1. 先查配置器独立审核并固定的目录快照。已收录的 ID 和版本只按固定构建判断。摘要不符时不得改走 GitHub。仅对未被固定的版本使用明确批准的 GitHub 规则。程序不能自行指定来源。
2. 独立固定来源目录与审核提交的摘要，联网结果无权改写规则。只查询已批准仓库的公开元数据。核对 `full_name`、`id`、`owner.id` 和仓库状态。仓库改名、转移、删除重建、变为私有或停用时停止匹配。不得跟随仓库重定向。显示结果前再次确认发布属于同一仓库。
3. 按标签核对独立附件。构建清单先看最新正式版，必要时在有限范围内查找对应版本。只按程序版本查找，命中后任何摘要或身份错误均停止。要求已发布、`draft=false`、`prerelease=false`、`immutable=true`。记录本次 Release ID、标签及附件 ID。只使用同一发布中的 `uploaded` 附件，要求 `digest` 为 `sha256:` 加 64 位十六进制。不得拼接不同发布的结果。
4. 核对最低版本、程序身份、入口、发布文件、启动规则和全部依赖。展示文件的开发者须与审核记录一致，项目地址须指向记录中的 GitHub 仓库。路径按 Windows 规则查重，拒绝别名冲突、保留设备名、目录越界和重解析点。沿用固定构建的文件大小、数量和注册覆盖限制。按授信对象显示标记，不得声称已逐版人工审核。
5. 查询超时、限流、证书异常、缺少摘要、名称重复、版本不符或任何文件无法确认时，均不给出 GitHub 匹配结果。失败后不沿用旧结果。只允许短期复用同一份有效证明，本地文件须重查。打开链接时重新核验。不影响普通启动和已有的固定构建核验。

GitHub 允许更改哪个版本标为 Latest。最低版本只限制下界，不能证明没有回退。同一程序版本换了摘要或检测到回退时需人工复核。已安装版本较旧时，未匹配最新正式版不能说明本机文件被篡改。联网实现须独立处理历史记录和撤销，不能把最新版本号直接当作信任依据。

只允许经系统证书验证的 HTTPS。元数据限定 `api.github.com`。构建清单如需跳转，只允许 GitHub 官方发布附件域，限制跳转次数和响应大小，不转发凭据。不得使用清单里的任意 URL。不得上传本地路径、配置、文件或摘要。此流程不安装、不更新也不执行程序。

## 离线检查

在仓库根目录用 PowerShell 检查 JSON 结构。以下命令已在 PowerShell 7.7 验证。前两行核对两个正式目录，后两行核对示例。

```powershell
Test-Json -LiteralPath ./catalog.json -SchemaFile ./schemas/catalog.schema.json
Test-Json -LiteralPath ./github-sources.json -SchemaFile ./schemas/github-sources.schema.json
Test-Json -LiteralPath ./examples/github-sources.json -SchemaFile ./schemas/github-sources.schema.json
Test-Json -LiteralPath ./examples/timer.build.json -SchemaFile ./schemas/github-build.schema.json
```

均应返回 `True`。再使用受信任版本的[离线检查脚本](../tools/check.ps1)检查重复键、重复 ID、版本数值、路径冲突、附件覆盖和示例的关联关系。两个目录和构建清单各自不超过 60000 字节，使用 UTF-8 无 BOM。

```powershell
./tools/check.ps1
./tools/check.ps1 -Sources ./examples/github-sources.json -Build ./examples/timer.build.json
```

检查外部 PR 时，使用已审核版本的脚本和 Schema，通过 `-Catalog`、`-Sources`、`-Build` 传入待查的本地 JSON 文件。不要运行投稿者提供的代码。脚本不联网，不确认仓库归属、真实附件或本机文件摘要，也不授予验证等级。
