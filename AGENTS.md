# AGENTS.md

本文件是本仓库的协作与发版约定，任何自动化 Agent 动手前必须先读。

## 仓库定位（关键）

`Sxuan-Coder/open-apex-drama` 是**唯一主仓**：代码、文档、tag、CI 与 Release 全部在这里完成。

- 应用内更新读取 `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest`
  （见 `lib/services/update_service.dart`），**发版必须发在本仓 Release**。
- 历史私有仓已归档，不再接收代码，也不要再往它发 Release——发错仓库用户收不到更新。

## 版本号规则

```
pubspec.yaml: version: <major>.<minor>.<patch>+<buildNumber>
buildNumber = major*100 + minor*10 + patch      # 1.1.2 -> 112
```

- patch 固定一位数（0–9），满 9 自动进位到 minor：`1.1.9 -> 1.2.0`
- 用 `tool/bump_version.ps1` 自增，不要手改：
  ```
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1        # patch+1
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1 -Version 1.2.0
  ```
- 该脚本拒绝两位 patch（防止 `1.2.10` 与 `1.3.0` 撞号）

### 注意：分 ABI 打包会加偏移

`flutter build apk --split-per-abi` 会让 APK 的实际 versionCode 变成
`1000*ABI + 基础码`（arm64 → 2112）。这是历史约定，正常现象。

**不要**为了"码值正好等于版本数字"改发通用 APK：
通用包码值 112 低于已安装分 ABI 包的 2000+/4000+，会被判定降级装不上；
而且通用包 117MB（打进了全 ABI 的 libmpv）。

## 发布标题与更新说明

- Release 标题固定格式：`ApexDrama vx.y.z`（x.y.z 取自 tag，不带 `+构建号`）
- 更新说明统一维护在根目录 **`updates.json`**，按版本号索引，`notes` 字段是
  **Markdown 字符串**（含标题/列表/加粗等全部原样渲染到 Release 正文）

```json
{
  "1.1.2": {
    "date": "2026-11-10",
    "notes": "## 本次更新\n\n**手机端控制栏修复**\n\n- 倍速/选集/收藏移到右侧"
  }
}
```

**正式版 vs 预发布（CI 按 `updates.json` 分流，缺条目不会失败）**：

- 顶层有 `<ver>` 且 `notes` 非空 → **正式版（stable）**：正文取 `notes`，不标 prerelease。
- 顶层没有条目 → **预发布（prerelease）**，不会报错中断，两种子模式：
  - `prerelease.<ver>.notes` 非空（`pre-manual`）：正文**原样**用这段手写摘要，**不自动追加**
    `What's Changed` 和下载徽标（想要就手写进 `notes`）。`prerelease` 下的 key 不会被应用内
    更新当成稳定版，**禁止**把预发布版本号直写进 `updates.json` 顶层。
  - 两者都没有（`pre-generated`）：自动 `--generate-notes` 生成 `What's Changed` / `Full Changelog`
    （只统计经 PR 合入的条目，直推 master 的 commit 不进 What's Changed），再由
    `tool/build_release_notes.py` 插入「预发布版本」说明和「多平台下载」徽标。
- 预发布转正：先在 `updates.json` 顶层补好 `<ver>` 条目，再跑
  `powershell -ExecutionPolicy Bypass -File tool\promote_release.ps1 -Version <ver>`
  （不换包、不动 tag：去掉 prerelease、标 latest，把 `notes` 插到 `What's Changed` 前并补徽标）。

**贡献者致谢（必须）**：`notes` 里每个功能块，把贡献者 @ 在**该功能标题行的末尾**，
紧跟功能名，而不是另起一句「感谢……」：

```markdown
## 本次更新

**封面加载更快了** @ELDment

- 看过的封面会存在手机或电脑里，一周内再打开直接本地读取，不用重新下载
```

只 @ 本版本在这个功能上真正有代码合入的外部贡献者（GitHub 用户名）；维护者自己的
提交不计入，没有外部贡献的功能不加 @。

致谢写在 Release 正文里（即 `notes`），这是**手写项**；README 的「代码贡献」头像块
由 CI 自动刷新（见下文），两者互不替代。

## 产物命名约定

| 平台 | 文件名 |
|---|---|
| Android arm64 | `ApexDrama-v<ver>-arm64-v8a.apk` |
| Android armv7 | `ApexDrama-v<ver>-armeabi-v7a.apk` |
| Windows 安装器 | `ApexDrama-<ver>-windows-x64-setup.exe` |
| Windows 便携版 | `ApexDrama-<ver>-windows-x64.zip` |
| iOS（未签名） | `ApexDrama-<ver>_ios_unsigned.ipa` |
| macOS 通用包 | `ApexDrama-<ver>-macos-universal.zip` |
| Linux x64 桌面包 | `ApexDrama-<ver>-linux-x64.tar.gz` |

CI 每次发版固定产出并上传**上面这 7 个资产**（五个构建 job：Android 出 2 个 APK，其余各 1 个）。
Android APK 带 `v` 前缀，Windows / macOS / Linux 包不带；应用内更新按 `arm64-v8a` /
`windows-x64` / `linux-x64` / `macos-universal` 等特征筛选，挑不到会回退 Release 页面。

iOS 包用下划线连接版本号且没有 `v` 前缀；该包**未签名**，需使用
AltStore / SideStore / Sideloadly 自签安装。2026-12-01 已由维护者在 Mac 上的
iOS 模拟器验证播放与基本使用正常。后续发版只追加自签安装指引，不再固定添加
「iOS 未测试 / 未验证 / 可能无法播放」提示；模拟器验证不表述为真机验证。
macOS 使用 Universal 通用包，支持 Intel x86_64 与 Apple Silicon arm64，最低 macOS 13.0。
Linux 包解压得到 `bundle/`，已接入应用内更新：资产按 `linux-x64.tar.gz` 挑，
下载完成后由随包的 `data/update.sh`（`linux/runner/update.sh` 经 CMake 装入 bundle）
等本进程退出、替换安装目录并重新打开。
注意：CI **不上传** `ApexDrama-install.sh`，`tool/install.sh` 注释里写的
`releases/latest/download/ApexDrama-install.sh` 链接当前是 404——不要往 Release 正文
或 README 里放这个链接；Linux 应用内更新也不依赖它。

## 发版流程

推荐直接走 CI：推送 `v*.*.*` tag 即自动构建全部 5 个平台并发布到本仓 Release。
`release.yml` 虽声明了 `workflow_dispatch`，但 `publish` 强制校验 ref 是 `v*.*.*` tag，
在分支上手动 Run workflow 必然失败，发版只认推 tag。

```bash
# 0. 确保在干净的 master 且已对齐 origin/master（并行会话下先用 worktree 隔离）
# 1. 自增版本号
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1

# 2. 编辑 updates.json：正式版写顶层 "<ver>" 条目（含非空 notes）；预发布可省略

# 3. 提交并打 tag（提交前核对 pubspec 与 tag 一致）
git add pubspec.yaml updates.json && git commit -m "chore: 发版 v<ver>（<摘要>）"
git tag -a v<ver> -m "ApexDrama v<ver>"
git push origin HEAD:master && git push origin v<ver>
```

本地兜底构建（正常发版不需要；工作区有未提交改动时必须用 worktree 隔离）：

```bash
git worktree add ../_release_v<ver> v<ver>
cd ../_release_v<ver> && flutter pub get
flutter build apk --release --split-per-abi
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
# macOS 在 Mac 上另跑：./tool/build_macos_sdk.sh && SKIP_SDK=1 ./tool/package_macos.sh
```

手动发布（仅 CI 不可用时；正式包签名密钥在仓库外，本地打 Android 前确认 `key.properties`）：

```bash
# 7 个资产缺一不可（正式版正文用 updates.json 的 notes 生成 NOTES.md）
gh release create v<ver> -R Sxuan-Coder/open-apex-drama \
  --title "ApexDrama v<ver>" --notes-file <说明.md> --target master \
  "dist/ApexDrama-v<ver>-arm64-v8a.apk" \
  "dist/ApexDrama-v<ver>-armeabi-v7a.apk" \
  "dist/ApexDrama-<ver>-windows-x64-setup.exe" \
  "dist/ApexDrama-<ver>-windows-x64.zip" \
  "dist/ApexDrama-<ver>-macos-universal.zip" \
  "dist/ApexDrama-<ver>-linux-x64.tar.gz" \
  "dist/ApexDrama-<ver>_ios_unsigned.ipa"

# 若 Release 已存在：不要重复 create 或删除，改用 edit + upload --clobber
gh release edit v<ver> --notes-file <说明.md>
gh release upload v<ver> dist/ApexDrama-* --clobber

# 校验（正式版应为 tag 本身；预发布会指向上一正式版）
gh api repos/Sxuan-Coder/open-apex-drama/releases/latest --jq '.tag_name, .name'
```

## 分支与 PR 门禁

- **改动超过 400 行必须走 PR**：单次改动（`git diff --stat` 的新增 + 删除行数合计）超过
  400 行时，禁止直接推 `master`，必须新建分支 → 提 PR → CI 全绿 → 合并。
- **大功能必须单一分支开发**：跨模块、涉及多个文件或需要多次提交的功能改动，新建
  `feat/` / `fix/` / `refactor/` 开头的独立分支完成，全部改动收在该分支上，合并后先把
  本地 `master` 对齐 `origin/master` 再开下一个分支；不允许长期并行的多条功能分支
  同时改同一批文件。
- **合并方式用 merge commit，不用 squash**：项目初期保留分支历史，便于回溯每条改动
  的完整提交序列；`gh pr merge <n> --merge --delete-branch`。
- PR 标题沿用 `<type>(scope): <summary>`，描述写清改动内容、验证方式与风险点。

## 其他约束

- **签名（重要）**：正式包使用固定 release keystore，**绝不能再用 debug 签名**——
  GitHub Actions runner 每次生成的 debug.keystore 都不同，会导致 APK 之间无法覆盖升级
  （v1.2.0 之前的历史版本即因此失败）。
  - keystore 存放在**仓库外**的本地密钥目录，例如 `<本地密钥目录>/apex-release.jks`
    （alias `apex`，密码与证书指纹离线备份；丢失后所有已安装用户都无法再覆盖升级）
  - 本地：`android/key.properties`（已 gitignore）指向该文件
  - CI：Secrets `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` /
    `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`，release.yml 构建前还原；
    缺 secret 时 Android job 直接报错退出，**不允许**回退临时签名
  - `android/key.properties` 的 keystore 路径若含非 ASCII 字符：Gradle 必须用
    `InputStreamReader(FileInputStream(file), Charsets.UTF_8)` 读取。
    Java `Properties.load(InputStream)` 默认按 ISO-8859-1 解码，会读出乱码。
  - 校验签名（必须是 `CN=ApexDrama`，出现 `CN=Android Debug` 说明签名配置没生效）：
    ```bash
    apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    ```
  - **切换签名的一次性代价**：v1.2.0 及更早版本用户升级到 v1.2.1+ 需卸载重装一次
    （旧 APK 的 debug 签名私钥随 CI runner 销毁，无法找回）；重装后通过 WebDAV
    同步可恢复收藏与观看记录。
- **Inno Setup**：`tool/package_windows.ps1` 在常见安装路径与可选的本机工具目录中
  查找 ISCC，缺失时只出 zip 不出 setup.exe；CI 用 `choco install innosetup`。
- **产物归档**：本地 `dist/` 已入 gitignore，构建产物另存一份留档。
- **SDK 原生库**：`openhongguo` 通过 git 依赖引用自维护 fork（含预编译
  `libgojni.so` / `core.jar` / `openhongguo.dll`）。上游发版不及时时，只要上游
  `main` 已含修复，就由我们在 fork 中从源码重建、升插件版本并更新 `pubspec.yaml`
  的 `ref`，不等上游 release；步骤见 fork 内 `windows/BUILD_DLL.md`。

## 自动发版（GitHub Actions）

`.github/workflows/release.yml`：推送 `v*.*.*` tag 即触发，全自动构建并发布到
**本仓库** Release，无需本地打包。

流程（版本号统一从 tag 解析并回填 `pubspec.yaml`，5 个构建 job 并行，`publish` 汇总）：

1. `android`（ubuntu-latest）：正式 keystore 签名 → `flutter build apk --release --split-per-abi`
2. `windows`（windows-latest）：`choco install innosetup` → `tool/package_windows.ps1`
3. `macos`（macos-15）：Go 1.27 编 universal 静态库 → `SKIP_SDK=1 ./tool/package_macos.sh` →
   `tool/verify_darwin_video_plugin.py` 校验产物含真实视频插件符号（防空 stub 黑屏）
4. `ios`（`xcode-27` runner 镜像，默认 Xcode 27.1）：`flutter build ios --release --no-codesign` →
   校验 `DTSDKName >= 27.1`（iPhone Duo 内屏铺满要求）→ 打未签名 IPA → 校验视频插件
5. `linux`（ubuntu-24.04，钉死 24.04 防 glibc 过高）：Go 1.27 编 `libopenhongguo.so` →
   `flutter build linux --release` → 打 `bundle/` 为 tar.gz
6. `publish`（ubuntu-latest）：下载全部 5 个 artifact → 按 `updates.json` 判 `stable` /
   `pre-manual` / `pre-generated` 三种模式 → 建/改 Release（`ApexDrama vx.y.z`）并上传 7 个资产。
   已存在同名 Release 时走 `gh release edit` + `gh release upload --clobber`，幂等可重跑。

**权限要求**：`publish` job 使用仓库默认 `GITHUB_TOKEN`，需 `contents: write`
（已在 workflow 中声明）。不再需要跨仓 PAT。

### 贡献者头像（随发版刷新）

`.github/workflows/contributors.yml`：同样由 `v*.*.*` tag 触发（也可手动触发），
按 GitHub 贡献者接口重写 README「代码贡献」一段（`<!-- contributors:start/end -->`
之间）的头像列表并提交到 `master`；名单没变则不提交。**不要手改这两个标记之间的
内容**，下次发版会被覆盖；要调整样式改工作流里的模板。

常见失败：

| 现象 | 原因 | 处理 |
|---|---|---|
| 403 `Resource not accessible by integration` | job 缺少 `contents: write` | 检查 `publish.permissions` |
| Android job 报缺少签名 Secrets | 4 个 `ANDROID_*` 未配置 | 在仓库 Settings → Secrets 补齐 4 项 |
| iOS job 排队约 15 分钟后被取消（steps 为空） | `xcode-27` 跑机池容量紧张，未分到 runner 被 GitHub 超时取消 | `gh run rerun <run-id> --job <ios的job-id>` 重跑该 job（偶发，重跑常能通） |
| iOS job 报 `iOS SDK ... 过旧` | runner 默认 Xcode 被镜像回退到 27.1 以下 | 不要硬发，查镜像默认版本或指定含 27.1+ 的 Xcode |

**单个任务失败/被取消时的重跑**：优先只重跑该 job，不要重推 tag 或删 Release：

```bash
# 先查 databaseId（注意：网页 URL 里的数字不是 --job 要的 ID）
gh run view <run-id> --repo Sxuan-Coder/open-apex-drama --json jobs --jq '.jobs[] | {name, databaseId}'
gh run rerun <run-id> --repo Sxuan-Coder/open-apex-drama --job <databaseId>
```

`publish` 是被取消/失败的构建 job 的下游依赖，目标 job 重跑成功后 `publish` 会接着跑；
其他已成功平台的产物跨 attempt 保留，`publish` 对已存在 Release 幂等覆盖（用 `--job` 指定
`publish` 自身的 databaseId 也可单独补发）。多个任务失败时也可加 `--failed` 批量重跑。

CI 完全不可用时的本地兜底（确认 5 个 artifact 都下载齐、7 个文件都在目录里）：

```bash
RUN=<run-id>
for a in android windows macos ios linux; do
  gh run download $RUN --repo Sxuan-Coder/open-apex-drama -n $a -D /tmp/rel
done
ls /tmp/rel   # 应为 7 个文件（见「产物命名约定」表）
```

## 发版踩坑（跨会话必看）

1. **版本号只认 tag**：CI 会用 tag 覆写 `pubspec.yaml` 的 version，本地手改不会改变
   Release 版本；tag 必须 `vx.y.z`（单数字 patch）。tag 推送后**不要移动/重打**，
   需要修正就发新版本。
2. **升级失败先看签名再看版本号**：`INSTALL_FAILED_UPDATE_INCOMPATIBLE` 几乎都是
   签名证书不一致（用上面的 `apksigner` 对比两个 APK 的 SHA-256）。versionCode
   在分 ABI 后会加 2000/1000 偏移，单纯比大小容易误判。
3. **v1.2.0 及更早的 Release 全部是临时 debug 签名**（每次 CI runner 重新生成），
   彼此不能覆盖安装；v1.2.1 起才统一为固定 keystore。不要把旧版的"能升级"当作先例。
4. **不要给用户装 `--dart-define=USE_MOCK=true` 的包验收**：全站内容都会是 mock
   短剧，会被误认为数据/同步出问题；发版构建不带该 define。
5. **正式版发版前必须写 `updates.json` 顶层条目**：缺条目 CI 不会失败，而是静默发成
   **预发布**；发正式版后核对发布日志里的「发布模式：stable」与 Release 的 `isPrerelease=false`。
6. **本地 release 构建**：`android/key.properties` 存在即用正式签名；不存在会回退
   debug，仅限开发，不要拿来发版。

注意：

- 用自动发版时**不要**再手工执行 `gh release create`；重跑一律走 `gh run rerun`
- **不要为了重跑删掉已发布的 Release 或移动/重推 tag**：CI 已幂等（`edit` + `upload --clobber`），
  删 Release 会作废所有已分发的下载链接
- 本地 `tool/bump_version.ps1` 仍可用于开发期改动版本号；CI 会以 tag 为准覆盖
- Android 构建需要联网下载 media_kit 的 4 个 libmpv jar，GitHub runner 可直连；
  若日后网络受限，需改用 Actions cache 预置
