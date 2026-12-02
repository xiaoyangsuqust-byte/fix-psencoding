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

## 自己验一遍

不用准备夹具，下面这段造出四种状态，跑一遍就知道它判得对不对（`$false` 就是不写 BOM）：

```powershell
$dir = Join-Path $env:TEMP "psbom-demo"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$utf8Bom   = New-Object System.Text.UTF8Encoding($true)

# 1. 中文 + 无 BOM —— 期望 need-bom
[System.IO.File]::WriteAllText("$dir\cn-no-bom.ps1", "# 中文注释`r`nWrite-Host 'hi'`r`n", $utf8NoBom)
# 2. 纯 ASCII —— 期望 ok-ascii（不该被动）
[System.IO.File]::WriteAllText("$dir\ascii.ps1", "# plain`r`nWrite-Host 'hi'`r`n", $utf8NoBom)
# 3. GBK 编码 —— 期望 bad-utf8（不该被动）
$gbk = [System.Text.Encoding]::GetEncoding(936).GetBytes("# 中文`r`nWrite-Host 'hi'`r`n")
[System.IO.File]::WriteAllBytes("$dir\gbk.ps1", $gbk)
# 4. 中文 + 有 BOM —— 期望 ok-bom
[System.IO.File]::WriteAllText("$dir\with-bom.ps1", "# 中文`r`nWrite-Host 'hi'`r`n", $utf8Bom)

.\Fix-PsEncoding.ps1 -Path $dir      # 期望：2 正常、1 需要补 BOM、1 要人工看
.\Fix-PsEncoding.ps1 -Path $dir -Fix # 只补第 1 个
```

用它自己扫一遍自己的脚本目录，也是最实在的测试。## 它不做什么

- **不改内容**。一个字节都不动，只在开头插 3 个字节。
- **不碰纯 ASCII 文件**。没有中文就不需要 BOM，少一次改动少一个风险。
- **不碰不是合法 UTF-8 的文件**。这类硬加 BOM 会更糟——本来 PS 按 GBK 读得好好的，加了 BOM 就变成「声明是 UTF-8 但内容是 GBK」。
- **不做编码转换**。GBK → UTF-8 是另一件事，需要人确认原编码，不能猜。
- **不碰 `.cmd` / `.bat`**。那是另一套规矩（cmd 要 GBK 码页 + CRLF），混在一起修会出事。

## 什么时候不该用

- 文件是给 PowerShell 7 用的、且明确要求无 BOM —— PS 7 默认按 UTF-8 读，不需要 BOM（但**有** BOM 也没问题）。
- 文件要提交到要求「无 BOM」的 lint 规则里 —— 那应该改 lint 规则或者改 PS 版本，不是改注释。
- 你在用 Git，且团队对 BOM 有约定。

## 跑测试

```powershell
.\tests\run-tests.ps1
```

13 项断言，全在临时目录里现造现删，不留垃圾。测的是「判定对不对」和「该改的改了、不该改的没动」，
不是「程序没崩」。CI 在 GitHub Actions 上跑同一份（`.github\workflows\ci.yml`，windows runner + PS 5.1）。
一个跑出来的坑，记在这儿：**GitHub 网页编辑器和网页上传都不写 BOM**，所以仓库里那份
`tests\run-tests.ps1` 是无 BOM 的 UTF-8 —— 正好是这工具要修的东西。第一次 CI 就是死在这，
PowerShell 5.1 读不了它。现在 CI 第一步先让它修一遍自己再跑测试，那一步本身也算一次集成测试。

（想彻底避免的话：用 `git` 提交本地文件，别用网页编辑器改 `.ps1`。）
## 要求

PowerShell 5.1 或更高。零依赖，单文件。

## 许可

MIT

## tests 目录说明

这四个文件是给 `Fix-PsEncoding.ps1` 当夹具用的，故意做成四种不同的编码状态。
都**不要**用编辑器打开再保存 —— 一保存编码就变了，样本就废了。

| 文件 | 状态 | 期望判定 |
| --- | --- | --- |
| `cn-no-bom.ps1` | UTF-8、含中文、无 BOM | `need-bom` |
| `ascii.ps1` | 纯 ASCII | `ok-ascii`（不该被动） |
| `gbk.ps1` | GBK 编码、含中文 | `bad-utf8`（不该被动，要人工确认） |
| `with-bom.ps1` | UTF-8 带 BOM | `ok-bom` |

跑一遍：

```powershell
.\Fix-PsEncoding.ps1 -Path .\tests
# 期望：2 正常、1 需要补 BOM、1 要人工看，退出码 2
```

注意 `cn-no-bom.ps1` 在第一次跑 `-Fix` 之后会变成 `ok-bom`。
要重新造样本，用这个（`$false` 就是不写 BOM）：

```powershell
$text = "# 这是一个中文注释`r`nWrite-Host `"你好`"`r`n"
[System.IO.File]::WriteAllText(
    "$PWD\tests\cn-no-bom.ps1", $text, (New-Object System.Text.UTF8Encoding($false))
)
```

