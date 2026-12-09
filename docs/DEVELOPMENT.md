# 开发说明

## 源码边界

- `Sources/OiSpace/App.swift`：应用入口、窗口和外观配置。
- `Sources/OiSpace/Workspace/`：目录树、标签页、工作区切换和应用层存储。
- `Sources/OiSpace/Editor/`：原生文本编辑器、区块交互、Markdown 转换与媒体嵌入。
- `Sources/OiSpace/Board/`：看板、任务详情和属性编辑。
- `Sources/OiSpace/UI/`：共用控件、设计样式及窗口适配。
- `Sources/OiSpace/Development/`：样例快照数据与窗口截图工具。
- `Sources/OiSpaceKit/`：独立于 SwiftUI 和 AppKit 的数据模型、编辑规则与文件读写。

## 构建

```sh
./build.sh                 # Release，安装到 ~/Applications/OiSpace.app
./build.sh --debug         # Debug
./build.sh --open          # 安装并打开应用
```

`OISPACE_BUILD_DIR` 可覆写构建目录，默认值为 `~/Library/Developer/OiSpace/build`。`SIGN_IDENTITY` 默认值为 `-`（ad hoc）。脚本在替换已安装的应用前检查候选包的元数据和签名，不修改应用数据目录。图标构建使用 `Resources/Icon/AppIcon.png`；图标矢量源和图层规格也保存在同目录。

## 发布

在 `main` 上推送带注释的 `vMAJOR.MINOR.PATCH` 标签，标签注释作为发布说明。`.github/workflows/release.yml` 运行测试和布局检查，从标签设置应用版本，构建 arm64 和 x86_64 通用应用，随后发布 DMG 与 SHA-256 校验文件。版本包采用 ad hoc 签名，未接入 Apple 公证。

可在本地通过 `./build.sh --universal` 生成通用应用，`OISPACE_APP_PATH` 可指定输出 `.app` 路径。随后用 `./tools/package-dmg.sh /path/to/OiSpace.app /path/to/OiSpace.dmg` 制作镜像。

## 检查

```sh
swift test
./tools/grid-lint.sh
```

`./tools/selftest.sh` 与 `swift test` 运行同一套测试，前者使用构建脚本的缓存路径。

安装应用后，在有图形桌面的本机运行 `./tools/snap.sh`。脚本以独立样例数据生成浅色与深色截图，最后输出结果目录。不需要打开真实工作区。以下命令只生成 README 所用的示例页面：

```sh
shots=$(mktemp -d /tmp/oi-space-readme.XXXXXX)
app="$HOME/Applications/OiSpace.app/Contents/MacOS/OiSpace"
for page in board editor; do
  APP_STORE="$shots/$page.json" APP_PAGE="$page" APP_APPEARANCE=light \
    APP_SNAPSHOT="$shots/$page.png" "$app"
done
swift tools/check-layout.swift "$shots"/*-layout.json
```

`APP_STORE` 仅接受 `/tmp/` 下的路径。运行交互式样例时可设置 `APP_SEED=1`。不要将真实工作区、附件或包含个人内容的截图加入仓库。

## 设置与备份

`⌘,` 打开设置。工作区排序直接更新 `Library.spaces`，不会更改当前工作区和已打开页面。

备份导出一个 ZIP，包含 `Workspace.json` 和文档引用的 `Attachments` 文件。在线媒体保存原链接，不下载。若引用的本地附件缺失，导出失败且不会替换已有的备份。本版不提供导入或恢复入口。

## Git 提交

`main` 保留可构建的版本。每次提交聚焦一个改动；提交信息采用 Conventional Commits 格式 `类型(范围): 摘要`，范围可省略。

- `feat(editor): add block search`：新增功能。
- `fix(board): preserve card order on move`：修复行为。
- `docs: update build instructions`：更新文档。
- `refactor(workspace): separate navigation state`：调整结构但不改变行为。

提交前运行 `swift test`，界面变更另运行 `./tools/grid-lint.sh`。不要提交构建产物、真实工作区或本地凭据。

### 浮层交互

- 普通菜单打开后，可直接右键或 Control 点按未被遮住的侧栏条目、标签页或看板卡片来切换菜单。左键点击菜单外只关闭菜单，不将该次点击传给底下的内容。
- 搜索、重命名、附件插入、任务详情和删除确认隔离背景交互。系统对话框和文件选取器沿用原生行为。
- 文档的 `/` 菜单、选区工具栏和区块菜单不锁住工作区；编辑器暂停交互时关闭这些浮层。

### 文档表格

`/表格` 或 `/table` 插入表格。表格作为独立区块保存，格内编辑和结构变更共用正文的撤销历史。表格支持 TSV 多格粘贴；超出当前范围时补足行列。单元格默认垂直居中，可在表格设置中改为顶部对齐。单独输入或粘贴 HTTP(S) 网址可直接打开；通过单元格右键或选区工具栏可另设显示文字，整格链接可显示为卡片。Markdown 导出保留水平列对齐和行内内容，不保留垂直对齐、列宽、颜色或表格样式。
