#Requires -Version 5.1
<#
.SYNOPSIS
    修 PowerShell 脚本的编码坑：UTF-8 无 BOM 的中文注释会让 PS 5.1 按 ANSI 解析，轻则乱码，重则语法错误。

.DESCRIPTION
    为什么需要它：PowerShell 5.1（Windows 自带的那个）读 .ps1 时，没有 BOM 就按系统 ANSI 码页解码。
    中文注释在 UTF-8 里是 3 字节，被当成 GBK 解释后会吃掉后面的引号或括号，
    于是报 "Unexpected token" —— 而且报的位置往往在几十行之后，很难对。

    这个脚本只做一件事：找出「含非 ASCII 但没有 BOM」的 .ps1，给它们补上 BOM。
    它不猜、不改内容、不动纯 ASCII 文件，也不碰不是合法 UTF-8 的文件（那种要先查原编码）。

.PARAMETER Path
    文件或目录。目录默认递归。支持通配符。

.PARAMETER Check
    只报告，不改文件（默认行为）。

.PARAMETER Fix
    真正写入 BOM。

.PARAMETER Include
    扩展名过滤，默认 *.ps1,*.psm1,*.psd1。

.EXAMPLE
    .\Fix-PsEncoding.ps1 -Path C:\scripts

.EXAMPLE
    .\Fix-PsEncoding.ps1 -Path C:\scripts -Fix

.OUTPUTS
    每个文件一行状态；最后一行汇总。退出码：0 全都正常，1 有可修的，2 有无法自动处理的。
#>
[CmdletBinding(DefaultParameterSetName = 'Check')]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path,

    [Parameter(ParameterSetName = 'Check')]
    [switch]$Check,

    [Parameter(ParameterSetName = 'Fix')]
    [switch]$Fix,

    [string[]]$Include = @('*.ps1', '*.psm1', '*.psd1')
)

$ErrorActionPreference = 'Stop'

# 严格 UTF-8 解码器：遇到非法字节就抛异常，用来判断"这文件到底是不是 UTF-8"
$strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
$bomBytes = [byte[]](0xEF, 0xBB, 0xBF)

function Test-NonAscii {
    param([byte[]]$Bytes, [int]$Start = 0)
    for ($i = $Start; $i -lt $Bytes.Length; $i++) {
        if ($Bytes[$i] -gt 0x7F) { return $true }
    }
    return $false
}

function Get-Status {
    param([string]$FilePath)
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $body = if ($hasBom) { $bytes[3..($bytes.Length - 1)] } else { $bytes }
    if ($bytes.Length -eq 0) {
        return [pscustomobject]@{ File = $FilePath; Status = 'empty'; Bytes = 0 }
    }
    $nonAscii = Test-NonAscii -Bytes $body
    if ($hasBom) {
        try {
            $null = $strictUtf8.GetString($body)
            return [pscustomobject]@{ File = $FilePath; Status = 'ok-bom'; Bytes = $bytes.Length }
        } catch {
            return [pscustomobject]@{ File = $FilePath; Status = 'bom-not-utf8'; Bytes = $bytes.Length; Note = '有 BOM 但内容不是合法 UTF-8' }
        }
    }
    if (-not $nonAscii) {
        return [pscustomobject]@{ File = $FilePath; Status = 'ok-ascii'; Bytes = $bytes.Length }
    }
    try {
        $null = $strictUtf8.GetString($body)
    } catch {
        return [pscustomobject]@{ File = $FilePath; Status = 'bad-utf8'; Bytes = $bytes.Length; Note = '含非 ASCII 但不是合法 UTF-8（大概是 GBK），先确认原编码' }
    }
    return [pscustomobject]@{ File = $FilePath; Status = 'need-bom'; Bytes = $bytes.Length }
}

function Add-Bom {
    param([string]$FilePath)
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { return $false }
    $new = New-Object byte[] ($bytes.Length + 3)
    [Array]::Copy($bomBytes, 0, $new, 0, 3)
    [Array]::Copy($bytes, 0, $new, 3, $bytes.Length)
    [System.IO.File]::WriteAllBytes($FilePath, $new)
    return $true
}

# ── 收集目标文件 ─────────────────────────────────────
$targets = @()
$resolved = Resolve-Path -Path $Path -ErrorAction SilentlyContinue
if (-not $resolved) {
    Write-Host "找不到：$Path" -ForegroundColor Red
    exit 2
}
foreach ($r in $resolved) {
    $item = Get-Item -LiteralPath $r.Path
    if ($item.PSIsContainer) {
        foreach ($pat in $Include) {
            $targets += Get-ChildItem -LiteralPath $item.FullName -Filter $pat -File -Recurse -ErrorAction SilentlyContinue
        }
    } else {
        $targets += $item
    }
}
$targets = $targets | Sort-Object FullName -Unique

if ($targets.Count -eq 0) {
    Write-Host "没有匹配的脚本文件（$($Include -join ', ')）" -ForegroundColor Yellow
    exit 0
}

# ── 逐个检查 ─────────────────────────────────────────
$results = @()
foreach ($f in $targets) {
    $results += Get-Status -FilePath $f.FullName
}

$color = @{
    'ok-bom'        = 'DarkGray'
    'ok-ascii'      = 'DarkGray'
    'empty'         = 'DarkGray'
    'need-bom'      = 'Yellow'
    'bad-utf8'      = 'Red'
    'bom-not-utf8'  = 'Red'
}
foreach ($r in $results) {
    $note = if ($r.PSObject.Properties['Note']) { "  ($($r.Note))" } else { '' }
    $rel = $r.File
    if ($rel.Length -gt 90) { $rel = '...' + $rel.Substring($rel.Length - 87) }
    Write-Host ("  {0,-14} {1}{2}" -f $r.Status, $rel, $note) -ForegroundColor $color[$r.Status]
}

$needFix = @($results | Where-Object { $_.Status -eq 'need-bom' })
$broken = @($results | Where-Object { $_.Status -in @('bad-utf8', 'bom-not-utf8') })

# ── 修 ───────────────────────────────────────────────
$fixed = 0
if ($Fix -and $needFix.Count -gt 0) {
    foreach ($r in $needFix) {
        try {
            if (Add-Bom -FilePath $r.File) {
                $fixed++
                Write-Host ("  补上 BOM  ->  {0}" -f $r.File) -ForegroundColor Green
            }
        } catch {
            Write-Host ("  写失败    ->  {0}  {1}" -f $r.File, $_.Exception.Message) -ForegroundColor Red
        }
    }
}

# ── 汇总 ─────────────────────────────────────────────
Write-Host ''
$head = "共 {0} 个文件：{1} 正常，{2} 需要补 BOM，{3} 要人工看" -f `
    $results.Count,
    (@($results | Where-Object { $_.Status -like 'ok-*' }).Count),
    $needFix.Count,
    $broken.Count
Write-Host $head -ForegroundColor Cyan
if ($Fix) { Write-Host "这次补了 $fixed 个。" -ForegroundColor Green }
elseif ($needFix.Count -gt 0) { Write-Host "加 -Fix 就补上。" -ForegroundColor Yellow }

if ($broken.Count -gt 0) { exit 2 }
if ($needFix.Count -gt 0 -and -not $Fix) { exit 1 }
exit 0
