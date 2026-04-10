# 文件占用查看器

一个基于 PowerShell、WinForms 和 Windows Restart Manager 的小工具，用来定位“到底是谁正在占用这个文件或文件夹”，并把入口安装到 Windows 资源管理器右键菜单里。

## 功能概览

- 支持右键文件和文件夹
- 查看占用进程的 PID、进程名、应用名、可执行文件路径、命中的文件路径和匹配来源
- 文件夹模式会递归扫描文件，并显示实时进度
- 支持检测“目录本身被哪个进程打开着”的目录句柄占用
- 支持强制结束选中的占用进程
- 支持在资源管理器中定位到进程对应的可执行文件
- 支持将当前结果复制到剪贴板

## 适用场景

- 想重命名文件或文件夹，但资源管理器提示“正在使用中”
- 想删除目录，但系统只说“被占用”，却不告诉你是哪个程序
- 需要快速判断是终端、编辑器、解释器还是构建工具正在访问目标路径

## 项目结构

- `src/FileLockInspector/RestartManagerInterop.cs`：封装 Windows Restart Manager API
- `src/FileLockInspector/FileLockInspector.psm1`：查询逻辑、进度上报和 WinForms 界面
- `scripts/Open-FileLockInspector.ps1`：程序入口
- `scripts/Install-ExplorerContextMenu.ps1`：安装右键菜单
- `scripts/Uninstall-ExplorerContextMenu.ps1`：卸载右键菜单

## 安装

在 PowerShell 中执行：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Install-ExplorerContextMenu.ps1
```

安装后，在资源管理器中右键文件或文件夹，可以看到：

`Show programs using this item`

如果你使用的是新版 Windows 11 风格右键菜单，这个入口通常位于：

`显示更多选项` -> `Show programs using this item`

## 卸载

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Uninstall-ExplorerContextMenu.ps1
```

## 使用方式

直接打开图形界面：

```powershell
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt"
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\folder"
```

无界面输出：

```powershell
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt" -NoUi
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\folder" -NoUi
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\folder" -NoUi -OutputFormat Json
```

如果你怀疑右键菜单没有生效，可以先手动运行入口脚本做自检：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\folder"
```

如果启动失败，当前版本会直接弹出错误提示框。

## 界面说明

- 查询开始后会显示实时进度条，并提示当前已扫描文件数
- 文件夹模式会显示当前正在扫描的文件路径
- 表格中的 `Match source` 会区分是“文件占用”还是“目录句柄占用”
- `Force stop` 会强制结束当前选中的进程，并从当前列表中移除所有已经退出的进程
- `Show executable` 会在资源管理器中定位到所选进程的可执行文件
- `Copy` 会复制当前表格结果

## 实现方式

这个工具依赖 Windows 自带的 Restart Manager API 来查询文件占用情况，因此不需要额外安装第三方驱动或 Sysinternals 工具。

对于文件夹模式，当前实现会组合两类结果：

- 递归扫描目录中的文件，并聚合这些文件对应的占用进程
- 额外枚举系统句柄，识别“直接持有目标目录句柄”的进程

## 已知限制

- 查询结果依赖 Restart Manager 的可见性，不一定等同于内核层面的全部打开句柄
- 文件夹模式当前最多扫描前 2000 个文件，特别大的目录可能无法完全覆盖
- 目录句柄检测依赖系统句柄枚举和句柄复制，某些受保护进程可能无法完整读取
- 某些高权限系统进程可能无法完整读取到可执行文件路径或窗口标题
- 右键菜单当前安装在文件和文件夹上，还没有安装到目录空白背景上
