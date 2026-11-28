#Requires -Version 5.1
<#
.SYNOPSIS
    Fix-PsEncoding 的自测：造出四种编码状态，跑检查、跑修复，逐条断言。

.DESCRIPTION
    不依赖外部夹具——每次运行都在临时目录里现造，跑完删掉。
    断言的是「判定对不对」和「该改的改了、不该改的没动」，不是「程序没崩」。

    用法：
        .\tests\run-tests.ps1
    退出码 0 = 全过，1 = 有失败。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$script:passed = 0
$script:failed = 0

function Assert-Equal {
    param($Expected, $Actual, [string]$What)
    if ("$Expected" -eq "$Actual") {
        Write-Host ("  [ok]   {0}" -f $What) -ForegroundColor Green
        $script:passed++
    } else {
        Write-Host ("  [FAIL] {0} —— 期望 {1}，实际 {2}" -f $What, $Expected, $Actual) -ForegroundColor Red
        $script:failed++
    }
}

function New-Fixtures {
    param([string]$Dir)
    if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null

    $noBom = New-Object System.Text.UTF8Encoding($false)
    $withBom = New-Object System.Text.UTF8Encoding($true)
    $body = "# 中文注释，用来触发编码判定`r`nWrite-Host 'hi'`r`n"

    [System.IO.File]::WriteAllText("$Dir\cn-no-bom.ps1", $body, $noBom)
    [System.IO.File]::WriteAllText("$Dir\ascii.ps1", "# plain ascii`r`nWrite-Host 'hi'`r`n", $noBom)
    [System.IO.File]::WriteAllText("$Dir\with-bom.ps1", $body, $withBom)
    $gbk = [System.Text.Encoding]::GetEncoding(936).GetBytes($body)
    [System.IO.File]::WriteAllBytes("$Dir\gbk.ps1", $gbk)
}

function Get-First3 {
    param([string]$Path)
    $b = [System.IO.File]::ReadAllBytes($Path)
    return ($b[0..2] -join ',')
}

$tool = Join-Path (Split-Path -Parent $PSScriptRoot) 'Fix-PsEncoding.ps1'
if (-not (Test-Path $tool)) {
    Write-Host "找不到 Fix-PsEncoding.ps1：$tool" -ForegroundColor Red
    exit 1
}

$work = Join-Path $env:TEMP ("psbom-tests-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Fixtures $work

Write-Host ''
Write-Host '1) 检查模式：四种状态要判对，退出码 2' -ForegroundColor Cyan
$out1 = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Path $work 2>&1 | Out-String
$code1 = $LASTEXITCODE
Assert-Equal 'need-bom' ($(if ($out1 -match 'need-bom\s+\S*cn-no-bom\.ps1') { 'need-bom' } else { 'miss' })) 'cn-no-bom.ps1 判为 need-bom'
Assert-Equal 'ok-ascii' ($(if ($out1 -match 'ok-ascii\s+\S*ascii\.ps1') { 'ok-ascii' } else { 'miss' })) 'ascii.ps1 判为 ok-ascii'
Assert-Equal 'bad-utf8' ($(if ($out1 -match 'bad-utf8\s+\S*gbk\.ps1') { 'bad-utf8' } else { 'miss' })) 'gbk.ps1 判为 bad-utf8'
Assert-Equal 'ok-bom' ($(if ($out1 -match 'ok-bom\s+\S*with-bom\.ps1') { 'ok-bom' } else { 'miss' })) 'with-bom.ps1 判为 ok-bom'
Assert-Equal 2 $code1 '检查模式退出码'

Write-Host ''
Write-Host '2) 不该动的文件，修完还是原样' -ForegroundColor Cyan
$asciiBefore = (Get-FileHash "$work\ascii.ps1" -Algorithm SHA256).Hash
$gbkBefore = (Get-FileHash "$work\gbk.ps1" -Algorithm SHA256).Hash
$bomBefore = (Get-FileHash "$work\with-bom.ps1" -Algorithm SHA256).Hash

Write-Host ''
Write-Host '3) 修复模式：只补 need-bom 那一个' -ForegroundColor Cyan
$out2 = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Path $work -Fix 2>&1 | Out-String
Assert-Equal '239,187,191' (Get-First3 "$work\cn-no-bom.ps1") 'cn-no-bom.ps1 补上了 BOM'
Assert-Equal $asciiBefore (Get-FileHash "$work\ascii.ps1" -Algorithm SHA256).Hash 'ascii.ps1 没被改'
Assert-Equal $gbkBefore (Get-FileHash "$work\gbk.ps1" -Algorithm SHA256).Hash 'gbk.ps1 没被改'
Assert-Equal $bomBefore (Get-FileHash "$work\with-bom.ps1" -Algorithm SHA256).Hash 'with-bom.ps1 没被改'

Write-Host ''
Write-Host '4) 修完再检查：need-bom 归零，退出码变 2（还有 bad-utf8 要人工看）' -ForegroundColor Cyan
$out3 = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Path $work 2>&1 | Out-String
$code3 = $LASTEXITCODE
Assert-Equal 0 ([regex]::Matches($out3, 'need-bom').Count) '不再有 need-bom'
Assert-Equal 2 $code3 '仍有需要人工处理的文件，退出码 2'

Write-Host ''
Write-Host '5) 幂等：再修一次不报错、不改文件' -ForegroundColor Cyan
$before5 = (Get-FileHash "$work\cn-no-bom.ps1" -Algorithm SHA256).Hash
$null = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool -Path $work -Fix 2>&1
Assert-Equal $before5 (Get-FileHash "$work\cn-no-bom.ps1" -Algorithm SHA256).Hash '再跑一次 -Fix 文件没变'

Write-Host ''
Write-Host '6) 修好的脚本真的能跑' -ForegroundColor Cyan
$runOut = & powershell -NoProfile -ExecutionPolicy Bypass -File "$work\cn-no-bom.ps1" 2>&1 | Out-String
Assert-Equal 'hi' $runOut.Trim() '补了 BOM 的脚本执行输出正常'

Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host ("通过 {0} 项，失败 {1} 项" -f $script:passed, $script:failed) -ForegroundColor $(if ($script:failed -gt 0) { 'Red' } else { 'Green' })
if ($script:failed -gt 0) { exit 1 }
exit 0
