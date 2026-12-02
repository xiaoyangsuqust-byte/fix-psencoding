# 测试样本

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
