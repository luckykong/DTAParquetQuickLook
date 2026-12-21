# DTA Parquet Quick Look

[中文](#中文) | [English](#english)

## 中文

一个轻量的 macOS Quick Look 扩展。在 Finder 中选中 Stata `.dta` 或
Apache Parquet `.parquet` 文件并按空格，即可用对齐的表格快速查看数据结构。

### 功能

- 显示全部变量，不限制列数。
- 显示变量名、数据类型、文件大小、总行数和变量数。
- 默认显示 Stata 元数据：变量标签（variable labels）、值标签
  （value labels）、数据标签（data label）与时间戳；可通过配置关闭。
- 点击列名可在右侧面板查看该列统计：缺失数/率、唯一值数、数值列的
  min/max/mean、取值频率 Top-5（统计基于预览行，不读取全表）。
- 支持中文、英文、数字、空字符串和缺失值。
- 表头和行号固定，支持横向及纵向滚动。
- 不超过 2,000 行且不超过 100,000 个单元格时，提供
  `First 50 / All N` 切换。
- 更大的数据集只读取前 500 行，提供 `First 50 / First 500` 切换，
  不会读取完整数据文件。
- 以上行数，以及数字精度、文本宽度、值标签显示方式、缺失值突出显示、统计
  面板、外观、字号和窗口大小，都可在设置窗口中调整（见“配置”）。
- 行数切换用纯 CSS（radio + `:checked`），元数据折叠用 `<details>`；
  统计面板使用轻量 JavaScript（数据在 Python 端转义后注入）。

### 系统与依赖

- macOS 12 或更高版本。
- Python 3，以及 `pandas`（>=2.2）、`pyarrow`（>=10）（配置方法见下文
  “安装”第 1 步；也可用仓库根目录的 `requirements.txt` 安装）。
- 仅从源码构建时需要 Apple Command Line Tools：`xcode-select --install`。
  不需要安装完整 Xcode。

### 构建

以下两种方式获取应用，任选其一。

**方式一：下载发布版本**

从 [GitHub Releases](https://github.com/luckykong/DTAParquetQuickLook/releases)
下载预编译的 `DTA Parquet Quick Look.app`。无需构建，直接进入下文“安装”。

> 预编译应用为 ad-hoc 签名、未经过 Apple 公证，macOS Gatekeeper 可能阻止从
> 网络下载的应用。若核对 Release 中的 SHA-256 校验值后仍信任该文件，可在
> 安装后执行：
>
> ```bash
> xattr -dr com.apple.quarantine "/Applications/DTA Parquet Quick Look.app"
> ```

**方式二：从源码构建**

```bash
./build.sh
```

构建产物位于 `build/DTA Parquet Quick Look.app`。

**发布（维护者）**

向 `main` 推送一个版本 tag（`v*`）即可自动构建并发布 GitHub Release：

```bash
git tag v0.4.0 && git push origin v0.4.0
```

GitHub Actions 会自动从 tag 名同步版本号、编译签名、打包 zip（含 SHA-256
校验值）并创建 Release，无需本地构建上传。

### 安装

#### 第 1 步（必须）：准备 Python 环境

> **重要：应用不内置 Python、pandas 或 PyArrow。** 跳过本步骤直接打开预览，
> 只会看到类似 `DATA PREVIEW ERROR: ModuleNotFoundError: No module named
> 'pyarrow'` 的错误，看不到数据。请准备一个安装了 `pandas` 和 `pyarrow`
> 的 Python 环境，并在第 3 步的设置界面中填入它的解释器路径。

```bash
conda create -n dta-parquet-quicklook python pandas pyarrow
conda activate dta-parquet-quicklook
which python   # 记下这个路径，稍后在设置界面中填入
```

不使用 conda 时，也可以用其它 Python（例如 Homebrew 的 python3）安装
`pandas` 和 `pyarrow`。未填写路径时，程序会自动检查常见的 Homebrew、Conda
和系统 Python 路径，但这些解释器通常没有安装依赖，请不要依赖自动检测。

使用 uv 或 venv 时，请填写环境目录内的 `bin/python`，例如
`/path/to/env/bin/python`。它通常是一个符号链接；不要填写它指向的真实路径，
因为那是公共解释器，不包含该环境里安装的包。

#### 第 2 步：安装应用并注册扩展

```bash
pluginkit -r "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex" 2>/dev/null || true
rm -rf "/Applications/DTA Parquet Quick Look.app"
ditto "build/DTA Parquet Quick Look.app" "/Applications/DTA Parquet Quick Look.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "/Applications/DTA Parquet Quick Look.app"
pluginkit -a "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex"
qlmanage -r cache
qlmanage -r
```

使用下载的发布版本时，把 `ditto` 命令中的源路径
`build/DTA Parquet Quick Look.app` 替换为解压后应用的实际路径，其余命令不变。

#### 第 3 步：打开设置界面，填入 Python 路径

双击打开 `/Applications/DTA Parquet Quick Look.app`，在设置窗口中：

1. 填入第 1 步记录下的 Python 解释器路径（也可点“浏览…”选择，符号链接会
   原样保留）。
2. 按需调整其它选项；点“恢复默认”可填回默认值（不影响 Python 路径）。
3. 点“保存”。路径无效时不会保存；路径有效时会检查该 Python 能否导入
   `pandas` 和 `pyarrow`，并显示结果。

配置保存在 `~/Library/Application Support/DTA Parquet Quick Look/config.json`。

#### 第 4 步：启用扩展

如果 Finder 尚未启用扩展，请在“系统设置 → 通用 → 登录项与扩展 → Quick Look”
中启用 DTA Parquet Preview。重新安装后，关闭并重新打开已有的 Quick Look 窗口。

`qlmanage -r cache` 清除预览缓存，`qlmanage -r` 重启 Quick Look 守护进程。
如果扩展显示为已启用、但按空格仍看不到数据，通常是注册记录陈旧或系统缓存了
旧的失败结果，重新执行上面这组命令即可恢复。

### 配置

配置保存在 `~/Library/Application Support/DTA Parquet Quick Look/config.json`，
推荐通过设置界面修改（双击打开应用即可）。

| 字段 | 类型 | 默认 | 说明 |
|------|------|------|------|
| `python_path` | 字符串 | 空 | Python 解释器的绝对路径 |
| `timeout_seconds` | 整数 5–60 | `15` | 渲染超时（秒） |
| `initial_rows` | 整数 10–1000 | `50` | 默认显示的行数 |
| `extended_rows` | 整数 50–10000 | `500` | 大文件最多读取的行数；变量很多时会自动减少，但不低于 500 |
| `max_full_rows` | 整数 0–50000 | `2000` | 可显示全部数据的行数上限 |
| `max_full_cells` | 整数 1000–500000 | `100000` | 可显示全部数据的单元格数上限 |
| `significant_digits` | 整数 3–17 | `10` | 数字的有效位数；整数部分始终完整显示 |
| `max_text_width` | 整数 8–400 | `32` | 单元格文本宽度（英文字符数），超出部分悬停查看 |
| `highlight_missing` | 布尔 | `false` | 突出显示缺失值和空值 |
| `show_metadata` | 布尔 | `true` | 是否显示变量标签、值标签、数据标签与时间戳 |
| `value_label_mode` | `code` / `label` / `both` | `code` | 有值标签的单元格显示数值、标签或两者 |
| `show_stats` | 布尔 | `true` | 是否显示列统计面板 |
| `stats_top_n` | 整数 1–50 | `5` | 统计面板列出的最常见取值个数 |
| `theme` | `auto` / `light` / `dark` | `auto` | 跟随系统、浅色或深色 |
| `font_size` | 数字 8–24 | `11.5` | 表格字号（像素） |
| `window_width`、`window_height` | 整数 500–3000、300–2000 | `1200`、`760` | 预览窗口大小 |

缺少或无效的字段使用默认值，超出范围的数字取最接近的允许值。调大行数和
单元格上限会使预览变慢。

```json
{
  "python_path": "/Users/you/miniconda3/envs/dta-parquet-quicklook/bin/python",
  "show_metadata": true
}
```

修改配置后，执行 `qlmanage -r cache && qlmanage -r`，并关闭、重新打开预览
窗口即可生效。

环境变量 `DTA_PARQUET_PYTHON` 可临时覆盖 `python_path`，优先级最高。旧版的
`python-path` 文件仍被识别（向后兼容），但新配置请使用 `config.json` 的
`python_path`。

如果配置的解释器不存在或不可执行，预览会直接显示该路径和错误，不会改用其它
Python。

### 元数据

默认显示的元数据包括：

- 变量标签（variable labels）显示在表头类型下方。
- 值标签（value labels，例如 `1 = Male, 2 = Female`）放在可折叠的
  “Value labels” 区块中，悬停单元格也可看到对应标签；也可设置为直接在
  单元格中显示标签。
- 数据标签（data label）与时间戳显示在顶部摘要区。

把 `show_metadata` 设为 `false` 可隐藏以上信息。

### 卸载

```bash
pluginkit -r "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex"
rm -rf "/Applications/DTA Parquet Quick Look.app"
qlmanage -r cache
qlmanage -r
```

### 隐私与安全

- 没有遥测、分析、账户系统或网络请求。
- 文件只在本机读取；预览数据不会保存到项目目录，也不会上传。
- Quick Look 提供程序运行在沙盒中，通过内嵌的本地 XPC 服务调用固定的
  Python 脚本；文件路径作为进程参数传递，不经过 shell。
- 所有表头和单元格内容在写入 HTML 前都会转义。
- 渲染任务有超时（默认 15 秒），并限制为完整的小型数据集或大型数据集的前
  若干行（默认 500 行）。

这不是经过第三方审计的安全产品。解析工作依赖 pandas 和 PyArrow；请及时更新
依赖。恶意构造的文件或包含极多变量的文件仍可能导致依赖解析错误或较高的内存
占用。不要用不受信任的管理员权限运行本项目。

### AI 构建声明

本项目的大部分代码、界面样式、构建脚本和文档由人工提出需求并在 AI 辅助下
生成、修改和调试。项目维护者对功能方向作出决定，并在本地完成了 DTA、Parquet、
大文件边界、Quick Look 交互、隐私字符串和签名检查。AI 辅助并不等同于独立的
安全审计；在生产环境或安全敏感场景使用前，请自行审查源码和依赖。

## English

A lightweight macOS Quick Look extension for Stata `.dta` and Apache Parquet
`.parquet` files. Select a file in Finder and press Space to inspect its
structure in an aligned table.

### Features

- Shows every variable without a column-count limit.
- Shows variable names, data types, file size, row count, and variable count.
- Shows Stata metadata by default: variable labels, value labels, data label,
  and timestamp; can be disabled via configuration.
- Click a column name to see its stats in a right-hand panel: missing
  count/rate, number of unique values, min/max/mean for numeric columns, and
  top-5 value frequencies (computed over the preview rows, never the full file).
- Handles Chinese and English text, numbers, empty strings, and missing values.
- Keeps headers and row numbers visible while scrolling.
- For datasets with at most 2,000 rows and 100,000 cells, offers a
  `First 50 / All N` switch.
- For larger datasets, reads at most the first 500 rows and offers a
  `First 50 / First 500` switch instead of loading the complete file.
- These row counts, as well as number precision, text width, value label
  display, missing-value highlighting, the stats panel, theme, font size, and
  window size, can be changed in the settings window (see Configuration).
- The row-count switch is pure CSS (radio + `:checked`) and metadata folds use
  `<details>`; the stats panel uses lightweight JavaScript (data is escaped on
  the Python side before injection).

### Requirements

- macOS 12 or later.
- Python 3 with `pandas` (>=2.2) and `pyarrow` (>=10) — configured in Step 1
  of Install below; see `requirements.txt` in the repository root.
- Apple Command Line Tools (`xcode-select --install`) — only needed when
  building from source. Full Xcode is not required.

### Build

Get the app in either of two ways.

**Option 1: download a release**

Download the prebuilt `DTA Parquet Quick Look.app` from
[GitHub Releases](https://github.com/luckykong/DTAParquetQuickLook/releases).
No build step is needed; continue with Install below.

> The prebuilt app is ad-hoc signed and not notarized by Apple; macOS
> Gatekeeper may block an app downloaded from the internet. After verifying the
> SHA-256 checksum published with the release, trusted users may run:
>
> ```bash
> xattr -dr com.apple.quarantine "/Applications/DTA Parquet Quick Look.app"
> ```

**Option 2: build from source**

```bash
./build.sh
```

The built app is placed at `build/DTA Parquet Quick Look.app`.

**Publishing (maintainers)**

Push a version tag (`v*`) to `main` to build and publish a GitHub Release
automatically:

```bash
git tag v0.4.0 && git push origin v0.4.0
```

GitHub Actions syncs the version from the tag, builds and signs, packages a zip
with a SHA-256 checksum, and creates the Release — no local build or upload.

### Install

#### Step 1 (required): prepare a Python environment

> **Important: the app does not bundle Python, pandas, or PyArrow.** If you
> skip this step, pressing Space will only show an error such as
> `DATA PREVIEW ERROR: ModuleNotFoundError: No module named 'pyarrow'`
> instead of your data. Prepare a Python environment with `pandas` and
> `pyarrow` installed, then enter its interpreter path in the settings window
> in Step 3.

```bash
conda create -n dta-parquet-quicklook python pandas pyarrow
conda activate dta-parquet-quicklook
which python   # remember this path; enter it in the settings window later
```

Without conda, any other Python (for example Homebrew's python3) also works
as long as `pandas` and `pyarrow` are installed in it. When no path is
configured, the app probes common Homebrew, Conda, and system Python locations,
but those interpreters usually lack the required modules — do not rely on
auto-detection.

With uv or venv, enter the `bin/python` inside the environment directory, for
example `/path/to/env/bin/python`. It is usually a symlink; do not enter the
path it points to, because that is the shared interpreter, which does not have
the packages installed in the environment.

#### Step 2: install the app and register the extension

```bash
pluginkit -r "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex" 2>/dev/null || true
rm -rf "/Applications/DTA Parquet Quick Look.app"
ditto "build/DTA Parquet Quick Look.app" "/Applications/DTA Parquet Quick Look.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "/Applications/DTA Parquet Quick Look.app"
pluginkit -a "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex"
qlmanage -r cache
qlmanage -r
```

When installing a downloaded release, replace the `ditto` source path
`build/DTA Parquet Quick Look.app` with the path of the unpacked app; the
other commands stay the same.

#### Step 3: open the settings window and enter the Python path

Open `/Applications/DTA Parquet Quick Look.app`. In the settings window:

1. Enter the Python interpreter path from Step 1 (or use "Browse…", which keeps
   symlinks as they are).
2. Adjust the other options as needed. "恢复默认" (restore defaults) fills in
   the default values and leaves the Python path alone.
3. Click "Save". An invalid path is not saved; for a valid one, the app checks
   whether that Python can import `pandas` and `pyarrow` and shows the result.

Configuration is stored at
`~/Library/Application Support/DTA Parquet Quick Look/config.json`.

#### Step 4: enable the extension

If Finder has not enabled the extension, enable DTA Parquet Preview in
System Settings → General → Login Items & Extensions → Quick Look. Close and
reopen any existing Quick Look window after reinstalling.

`qlmanage -r cache` clears the preview cache and `qlmanage -r` restarts the
Quick Look daemon. If the extension shows as enabled but pressing Space still
shows no data, the registration record is usually stale or a previous failure
is cached; rerunning the commands above restores it.

### Configuration

Configuration is stored at
`~/Library/Application Support/DTA Parquet Quick Look/config.json`; the
recommended way to change it is the settings window (open the app).

| Field | Type | Default | Meaning |
|-------|------|---------|---------|
| `python_path` | string | empty | Absolute path to the Python interpreter |
| `timeout_seconds` | integer 5–60 | `15` | Rendering time limit in seconds |
| `initial_rows` | integer 10–1000 | `50` | Rows shown at first |
| `extended_rows` | integer 50–10000 | `500` | Rows read from large files; reduced for files with many variables, but never below 500 |
| `max_full_rows` | integer 0–50000 | `2000` | Row limit for showing the complete data |
| `max_full_cells` | integer 1000–500000 | `100000` | Cell limit for showing the complete data |
| `significant_digits` | integer 3–17 | `10` | Significant digits of numbers; the integer part is always complete |
| `max_text_width` | integer 8–400 | `32` | Cell text width in Latin characters; hover to see the rest |
| `highlight_missing` | boolean | `false` | Highlight missing and empty values |
| `show_metadata` | boolean | `true` | Show variable labels, value labels, data label, and timestamp |
| `value_label_mode` | `code` / `label` / `both` | `code` | Show the value, its label, or both in cells with value labels |
| `show_stats` | boolean | `true` | Show the column stats panel |
| `stats_top_n` | integer 1–50 | `5` | Number of most frequent values in the stats panel |
| `theme` | `auto` / `light` / `dark` | `auto` | Follow the system, light, or dark |
| `font_size` | number 8–24 | `11.5` | Table font size in pixels |
| `window_width`, `window_height` | integer 500–3000, 300–2000 | `1200`, `760` | Preview window size |

Missing or invalid fields use the default, and out-of-range numbers use the
nearest allowed value. Raising the row and cell limits makes previews slower.

```json
{
  "python_path": "/Users/you/miniconda3/envs/dta-parquet-quicklook/bin/python",
  "show_metadata": true
}
```

After changing configuration, run `qlmanage -r cache && qlmanage -r` and close
and reopen the preview window.

The `DTA_PARQUET_PYTHON` environment variable temporarily overrides
`python_path` and takes the highest precedence. The legacy `python-path` file
is still recognized for backwards compatibility, but new configuration should
use `python_path` in `config.json`.

If the configured interpreter does not exist or is not executable, the preview
shows that path and an error instead of falling back to another Python.

### Metadata

The metadata shown by default includes:

- Variable labels, displayed under the type in each header cell.
- Value labels (e.g. `1 = Male, 2 = Female`), in a collapsible "Value labels"
  section; hovering a cell also shows its label, and cells can be set to show
  the label itself.
- The data label and timestamp, shown in the summary area.

Set `show_metadata` to `false` to hide all of the above.

### Uninstall

```bash
pluginkit -r "/Applications/DTA Parquet Quick Look.app/Contents/PlugIns/DTA Parquet Preview.appex"
rm -rf "/Applications/DTA Parquet Quick Look.app"
qlmanage -r cache
qlmanage -r
```

### Privacy and security

- No telemetry, analytics, accounts, or network requests.
- Files are read locally. Preview data is neither stored in the repository nor
  uploaded.
- The Quick Look provider is sandboxed. Its embedded local XPC service invokes
  a fixed Python script, and passes the file path as a process argument without
  using a shell.
- Headers and cell values are HTML-escaped before rendering.
- Rendering has a time limit (15 seconds by default) and is bounded to a
  complete small dataset or the first rows of a larger one (500 by default).

This project has not received an independent security audit. Parsing relies on
pandas and PyArrow; keep them updated. A maliciously crafted file or a dataset
with an extreme number of variables may still trigger parser errors or high
memory usage. Do not run the project with administrator privileges on
untrusted files.

### AI development disclosure

Most of the code, interface styling, build scripts, and documentation in this
project were generated, revised, and debugged with AI assistance from
human-provided requirements. The project maintainer made the product decisions
and performed local checks covering DTA and Parquet files, large-file bounds,
Quick Look interactions, privacy strings, and code signatures. AI assistance
is not an independent security audit. Review the source and dependencies before
using the project in production or security-sensitive environments.

## License

MIT. See [LICENSE](LICENSE).
