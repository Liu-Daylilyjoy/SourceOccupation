# 文件占用查看器

一个基于 PowerShell 和 Windows Restart Manager 的小工具，用来找出“当前是谁占用了这个文件”，并把入口安装到 Windows 文件管理器右键菜单里。

## 适用场景

- 想重命名文件，但资源管理器提示“文件正在使用中”
- 想删除文件，但系统只说“文件被占用”
- 需要快速定位到底是哪个进程在访问这个文件

## 项目结构

- `src/FileLockInspector/RestartManagerInterop.cs`：封装 Windows Restart Manager API
- `src/FileLockInspector/FileLockInspector.psm1`：查询逻辑与 WinForms 界面
- `scripts/Open-FileLockInspector.ps1`：程序入口
- `scripts/Install-ExplorerContextMenu.ps1`：安装右键菜单
- `scripts/Uninstall-ExplorerContextMenu.ps1`：卸载右键菜单

## 安装

在 PowerShell 中执行：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Install-ExplorerContextMenu.ps1
```

安装后，在资源管理器里右键任意文件，可以看到：

`Show programs using this file`

如果你使用的是新版 Windows 11 风格右键菜单，这个入口通常不会出现在第一层菜单，而是在：

`显示更多选项` -> `Show programs using this file`

## 卸载

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Uninstall-ExplorerContextMenu.ps1
```

## 命令行使用

如果你想先不安装右键菜单，也可以直接运行：

```powershell
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt"
```

无界面输出：

```powershell
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt" -NoUi
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt" -NoUi -OutputFormat Json
```

如果你怀疑右键菜单没有生效，可以先手动执行下面的命令做自检：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\Open-FileLockInspector.ps1 -TargetPath "C:\path\to\file.txt"
```

如果脚本启动失败，当前版本会直接弹出错误提示框。

## 实现方式

这个工具依赖 Windows 自带的 Restart Manager API 来查询哪些进程正在使用指定文件，因此不需要额外安装第三方驱动或 Sysinternals 工具。

## 已知限制

- 查询结果依赖 Restart Manager 的可见性，不一定等同于内核层面的“所有打开句柄”
- 某些高权限系统进程可能无法完整读取到可执行文件路径或窗口标题
- 当前右键菜单只安装在“文件”上，没有安装到文件夹或空白目录背景上
- 在新版资源管理器里，自定义菜单大多位于“显示更多选项”中
