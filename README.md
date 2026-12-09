![OiSpace · Documents and boards for macOS](docs/images/banner.svg)

# OiSpace

OiSpace 是一款原生 macOS 项目工作空间，用于编写块文档和管理看板任务。无需账号，数据保存在本地。

[下载](#下载) · [界面预览](#界面预览) · [从源码构建](#从源码构建) · [开发说明](docs/DEVELOPMENT.md)

## 下载

前往 [GitHub Releases](https://github.com/0ruuid/oi-space/releases/latest) 下载 macOS 通用版 `.dmg`，打开后将 OiSpace 拖入「应用程序」文件夹。支持 macOS 15 或更高版本，适用于 Apple Silicon 和 Intel Mac。

发布包使用 ad hoc 签名，未经 Apple 公证。若 macOS 阻止打开，可按「系统设置 → 隐私与安全性」中的提示操作，或[从源码构建](#从源码构建)。

## 界面预览

https://github.com/user-attachments/assets/a70312f0-5b3a-4542-aaeb-2cb34c5389e9

![OiSpace 浅色任务看板：北岸展览的四个任务列、类型标签和进度](docs/images/board.png)

![OiSpace 深色块文档：北岸展览的上线手册，包含表格、待办和行内代码](docs/images/document.png)

## 功能

| 模块 | 用法 |
| --- | --- |
| **工作区** | 每个工作区有独立的目录和标签页。通过侧栏横滑或底部圆点切换，切回时恢复上次打开的页面。 |
| **块文档** | 输入 `/` 插入标题、列表、待办、代码、表格或媒体。表格行高随内容变化，选中文字可调整字号与颜色。粘贴 Markdown 自动转换为可编辑区块，也可导出 Markdown。 |
| **任务看板** | 按项目自定义任务列和卡片字段。拖到另一列会改变任务状态，不会改动手填的进度。 |

单独粘贴链接时，可以保留 URL 或转为网页卡片。本地图片和视频可导入文档；Bilibili 和 YouTube 嵌入需要联网，能否播放取决于来源平台。

## 从源码构建

运行需要 macOS 15 或更高版本。构建需要 Swift 6.1 或更高版本及 macOS SDK；已用 Xcode 16.4 验证。

```sh
./build.sh
open "$HOME/Applications/OiSpace.app"
```

## 许可

OiSpace 采用 [MIT 许可证](LICENSE)。第三方组件和数据仍按[各自的许可证](Resources/Licenses)分发。
