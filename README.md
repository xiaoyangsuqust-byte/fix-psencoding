# Fix-PsEncoding

一个 PowerShell 脚本，只做一件事：**给「含中文但没有 BOM」的 `.ps1` 补上 UTF-8 BOM。**

## 为什么需要它

Windows 自带的 PowerShell 5.1 读脚本文件时，**没有 BOM 就按系统 ANSI 码页解码**（简体中文是 GBK/936）。
UTF-8 里一个汉字 3 个字节，GBK 里一个汉字 2 个字节 —— 字节一对齐就错位。后果分两种，都是实测的：

**第一种，只是乱码。** 下面这行存成无 BOM 的 UTF-8：

```powershell
Write-Host "你好"
```

跑起来输出 `浣犲ソ`。能跑，但中文全废。

**第二种，整个脚本解析失败。** 错位的字节里如果恰好有 `0x22`（`"`）、`0x27`（`'`）、
`0x7B`（`{`）这类，引号或括号会被提前或延后吞掉，解析器就报语法错。

实测例子（本机一个 70 行的脚本，中文只出现在两处 `'{...}'` 字符串里）：把 BOM 去掉再解析，

```
parseErrors=1
  行 38: Unexpected token '}' in expression or statement.
```

报在第 38 行，根子在第 35 行那句 `'{ "error": "找不到 Edge" }'`。**行号会带你去错的地方**，
这是这类问题最费时间的原因。

补上 3 个字节的 BOM，两种都没了。

## 用法

```powershell
# 只看，不改（默认）
.\Fix-PsEncoding.ps1 -Path C:\scripts

# 补 BOM
.\Fix-PsEncoding.ps1 -Path C:\scripts -Fix

# 单个文件
.\Fix-PsEncoding.ps1 -Path .\deploy.ps1 -Fix

# 只扫 .psm1
.\Fix-PsEncoding.ps1 -Path .\modules -Include *.psm1
```

输出每个文件一行状态：

| 状态 | 含义 |
| --- | --- |
| `ok-bom` | 有 BOM，内容也是合法 UTF-8 |
| `ok-ascii` | 纯 ASCII，不需要 BOM，不动 |
| `need-bom` | 含非 ASCII、没有 BOM —— **只有这一类会被修** |
| `bad-utf8` | 含非 ASCII 但不是合法 UTF-8（通常是 GBK），**不修**，要人工确认原编码 |
| `bom-not-utf8` | 有 BOM 但内容不是合法 UTF-8，**不修** |

退出码：`0` 全部正常，`1` 有可修的（加 `-Fix` 就能修），`2` 有需要人工处理的。

## 它不做什么

- **不改内容**。一个字节都不动，只在开头插 3 个字节。
- **不碰纯 ASCII 文件**。没有中文就不需要 BOM，少一次改动少一个风险。
- **不碰不是合法 UTF-8 的文件**。这类硬加 BOM 会更糟——本来 PS 按 GBK 读得好好的，加了 BOM 就变成「声明是 UTF-8 但内容是 GBK」。
- **不做编码转换**。GBK → UTF-8 是另一件事，需要人确认原编码，不能猜。
- **不碰 `.cmd` / `.bat`**。那是另一套规矩（cmd 要 GBK 码页 + CRLF），混在一起修会出事。

## 什么时候不该用

- 文件是给 PowerShell 7 用的、且明确要求无 BOM —— PS 7 默认按 UTF-8 读，不需要 BOM（但**有** BOM 也没问题）。
- 文件要提交到要求「无 BOM」的 lint 规则里 —— 那应该改 lint 规则或者改 PS 版本，不是改注释。
- 你在用 Git，且团队对 BOM 有约定。

## 要求

PowerShell 5.1 或更高。零依赖，单文件。

## 许可

MIT
