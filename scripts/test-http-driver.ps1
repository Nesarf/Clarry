# test-http-driver.ps1 - 验 http-llm 这条驱动路径：真的发出去了请求、真的把回答解析成 Order、
# 真的把 token 记进账本，而且对方出错或超时时这个世界不会跟着倒。
#
# 这一套存在的理由很具体：在此之前，全部运行记录（117 条、274 次问话）走的是 scripted 那个
# 不联网的桩，PromptChars 与 PromptTokens 恒为零。test-runs.ps1 里为此留过一句注释 ——
# 「断言的是这一列在，不是它大于零；真实的数字要等 HTTP 驱动接上去才有」。现在接上了，
# 这一套就来断言那个大于零。
#
# 不需要任何 key：它起一个本地假端点（scripts/fake-llm.ps1），端口 3099，跑完就杀掉。

param([string]$Base = 'http://127.0.0.1:3090', [int]$Port = 3099)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$fake = Join-Path $PSScriptRoot 'fake-llm.ps1'
if (-not (Test-Path -LiteralPath $fake)) { throw "缺这个文件：$fake" }

function Get-J([string]$p) { Invoke-RestMethod -Uri "$Base$p" -Method Get -TimeoutSec 30 }
function Post-J([string]$p, $b) {
    if ($null -eq $b) { Invoke-RestMethod -Uri "$Base$p" -Method Post -TimeoutSec 30 }
    else {
        Invoke-RestMethod -Uri "$Base$p" -Method Post -TimeoutSec 60 `
            -ContentType 'application/json' -Body ($b | ConvertTo-Json -Depth 10)
    }
}

$fails = 0
function Check([string]$label, [bool]$ok, [string]$detail) {
    if ($ok) {
        Write-Host ("  通过  {0}{1}" -f $label, $(if ($detail) { "  （$detail）" } else { '' })) -ForegroundColor Green
    } else {
        Write-Host ("  失败  {0}{1}" -f $label, $(if ($detail) { "  （$detail）" } else { '' })) -ForegroundColor Red
        $script:fails++
    }
}

# 假端点：每个阶段起一个新的，因为 -FailFirst 的计数活在进程里。
function Start-Fake([int]$failFirst = 0) {
    $exe = (Get-Process -Id $PID).Path
    $p = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden `
        -ArgumentList '-NoProfile', '-File', $fake, '-Port', $Port, '-FailFirst', $failFirst `
        -RedirectStandardOutput (Join-Path $env:TEMP "fake-llm-$Port.log") `
        -RedirectStandardError (Join-Path $env:TEMP "fake-llm-$Port.err.log")

    $body = '{"model":"probe","messages":[{"role":"user","content":"probe"}]}'
    $ready = $false
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 200
        try {
            $null = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/chat/completions" -Method Post `
                -ContentType 'application/json' -Body $body -TimeoutSec 3
            $ready = $true
            break
        } catch {
            # -FailFirst 会让这一探也拿到 500，那同样说明它已经起来了
            if ($_.Exception.Message -match '500') { $ready = $true; break }
        }
    }
    if (-not $ready) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; throw "假端点没起来（$Port）" }
    return $p
}

function Stop-Fake($proc) {
    if ($proc) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    # AcceptTcpClient 立即返回，但 socket 由系统回收，给它一拍
    Start-Sleep -Milliseconds 300
}

Write-Host '=== 0. 清场，建三个人'
Post-J '/api/loop/stop' $null | Out-Null
Start-Sleep -Milliseconds 300
Post-J '/api/scene/new?clueGoal=99' $null | Out-Null
foreach ($r in (Get-J '/api/tiers').residents) {
    if ($r.seated) { Post-J '/api/stage/leave' @{ id = $r.id } | Out-Null }
}

$cast = @(
    @{ id = 'hx1'; name = '爱丽丝'; role = '剑士' }
    @{ id = 'hx2'; name = '鲍勃';   role = '学者' }
    @{ id = 'hx3'; name = '卡萝尔'; role = '吟游诗人' }
)
foreach ($c in $cast) {
    Post-J '/api/character' @{
        id = $c.id; name = $c.name; isPlayer = $false
        sheet  = @{ role = $c.role; summary = ''; voice = ''; traits = @(); goals = @(); fears = @(); secrets = @(); relations = @{} }
        visual = @{ kind = 'none'; expressions = @() }
        agent  = @{ kind = 'llm'; autonomy = 'guided' }
    } | Out-Null
    Post-J '/api/stage/enter' @{ id = $c.id } | Out-Null
}
Check '三个人上了台' ((@((Get-J '/api/world').stage) | Where-Object { $_ -like 'hx*' }).Count -eq 3) (((Get-J '/api/world').stage) -join '、')

# --- 一、正常路径 -------------------------------------------------------------------
Write-Host '=== 1. 挂上 http-llm，真发一次请求'
$fakeProc = $null
try {
    $fakeProc = Start-Fake 0

    foreach ($c in $cast) {
        $r = Post-J '/api/driver/attach' @{
            id = $c.id; mode = 'http-llm'; endpoint = "http://127.0.0.1:$Port"
            model = 'fake-llm'; apiKey = 'not-a-real-key'
            temperature = 1.0; maxTokens = 200; timeoutMs = 20000
        }
        Check ("{0} 挂上了 http-llm" -f $c.id) ($r.kind -eq 'http-llm') $r.kind
    }

    $before = Get-J '/api/runs?take=2000'
    $beatsBefore = $before.beats
    $charsBefore = $before.promptChars
    $tokensBefore = $before.promptTokens

    Post-J '/api/loop/start' @{ intervalMs = 100; maxRounds = 2; userWaitMs = 10000 } | Out-Null
    $waited = 0
    $st = $null
    while ($waited -lt 60000) {
        Start-Sleep -Milliseconds 200
        $waited += 200
        $st = Get-J '/api/loop/status'
        if (-not $st.running) { break }
    }
    Check '两拍之后自己收了场' ($st -and -not $st.running) $(if ($st) { $st.stopReason } else { '拿不到状态' })

    $after = Get-J '/api/runs?take=2000'
    Check '账本多了行' ($after.beats -gt $beatsBefore) ("{0} → {1}" -f $beatsBefore, $after.beats)
    Check 'promptChars 从零变成非零' ($after.promptChars -gt $charsBefore) ("{0} → {1}" -f $charsBefore, $after.promptChars)
    Check 'promptTokens 从零变成非零' ($after.promptTokens -gt $tokensBefore) ("{0} → {1}" -f $tokensBefore, $after.promptTokens)

    $rows = @($after.rows | Where-Object { $_.promptChars -gt 0 })
    Check '至少有一拍真的吃了 prompt' ($rows.Count -gt 0) ("{0} 拍有字数" -f $rows.Count)
    if ($rows.Count -gt 0) {
        $r = $rows[-1]
        Check '那一拍记下了每秒几人' ($r.asked -gt 0) ("asked {0}" -f $r.asked)
        Check '那一拍没有过期的请求' ($r.lapsed -eq 0) ("lapsed {0}" -f $r.lapsed)
        # 反方向的断言：一切顺利的拍子上这一列必须是零，否则它只是噪声而不是账目。
        Check '那一拍没有失败的驱动' ($r.failed -eq 0) ("failed {0}" -f $r.failed)
    }

    Write-Host '=== 2. 三条行为分别归于三个人'
    $turns = @(Get-J '/api/history?take=40' | Where-Object { $_.actorId -like 'hx*' })
    Check '有人开了口' ($turns.Count -gt 0) ("{0} 条" -f $turns.Count)
    $speakers = @($turns | ForEach-Object { $_.actorId } | Select-Object -Unique)
    Check '不止一个人' ($speakers.Count -ge 2) ($speakers -join '、')
    Check '每条都有话说或有事做' (@($turns | Where-Object { [string]::IsNullOrWhiteSpace($_.text) }).Count -eq 0) '无空条'

    # 假端点按角色名轮换台词，所以三个人不该说出同一句 —— 若归属错了，他们会串位。
    $distinct = @($turns | ForEach-Object { $_.text } | Select-Object -Unique)
    Check '三条台词不是同一句' ($distinct.Count -ge 2) ("{0} 种" -f $distinct.Count)

    # --- 三、对方全错 -----------------------------------------------------------------
    Write-Host '=== 3. 端点每个请求都答 500 时，世界不倒'
    Stop-Fake $fakeProc
    $fakeProc = Start-Fake 100

    $alive = $true
    try {
        Post-J '/api/loop/start' @{ intervalMs = 100; maxRounds = 1; userWaitMs = 10000 } | Out-Null
        $waited = 0
        while ($waited -lt 40000) {
            Start-Sleep -Milliseconds 200
            $waited += 200
            $st = Get-J '/api/loop/status'
            if (-not $st.running) { break }
        }
    } catch { $alive = $false }
    Check '服务在错误面前活着' $alive '还能应答'
    Check '世界还读得出来' ((Get-J '/api/world').id.Length -gt 0) 'world 有 id'

    $led = Get-J '/api/runs?take=2000'
    # 这一列是这一套逼出来的：之前账本里没有「驱动失败」，asked 只数问了几个、quiet 只数
    # 没有开口理由的、ignored 是丢掉的行、lapsed 是过期的请求。八个驱动全超时，账本写出来
    # 的那一行和一场安静的戏一模一样。现在有 failed 了，这里就断言它。
    $withFail = @($led.rows | Where-Object { $_.failed -gt 0 })
    Check '失败被记进账本的 failed 列' ($withFail.Count -gt 0) ("{0} 拍有 failed" -f $withFail.Count)

    $st3 = Get-J '/api/loop/status'
    $failLines = @($st3.log | Where-Object { $_.text -match '没能开口' })
    Check '失败在循环日志里留了话' ($failLines.Count -gt 0) ("{0} 条" -f $failLines.Count)

    # --- 四、没人听 -------------------------------------------------------------------
    Write-Host '=== 4. 端点连不上时，驱动报超时而不是把服务拖死'
    Stop-Fake $fakeProc
    $fakeProc = $null

    foreach ($c in $cast) {
        Post-J '/api/driver/attach' @{
            id = $c.id; mode = 'http-llm'; endpoint = 'http://127.0.0.1:9'
            model = 'nobody'; apiKey = 'x'; timeoutMs = 2000
        } | Out-Null
    }

    $alive = $true
    try {
        Post-J '/api/loop/start' @{ intervalMs = 100; maxRounds = 1; userWaitMs = 10000 } | Out-Null
        $waited = 0
        while ($waited -lt 40000) {
            Start-Sleep -Milliseconds 200
            $waited += 200
            $st = Get-J '/api/loop/status'
            if (-not $st.running) { break }
        }
    } catch { $alive = $false }
    Check '连不上时服务也活着' $alive '还能应答'
    Check '世界仍然读得出来' ((Get-J '/api/world').id.Length -gt 0) 'world 有 id'

    $led2 = Get-J '/api/runs?take=2000'
    $withFail2 = @($led2.rows | Where-Object { $_.failed -gt 0 })
    Check '连不上也被记进 failed 列' ($withFail2.Count -gt 0) ("{0} 拍有 failed" -f $withFail2.Count)

    $st4 = Get-J '/api/loop/status'
    $deadLines = @($st4.log | Where-Object { $_.text -match '没能开口' })
    Check '连不上也在循环日志里留了话' ($deadLines.Count -gt 0) ("{0} 条" -f $deadLines.Count)
    Check '连不上没把服务拖垮' ((Get-J '/api/health').ok) 'health 还是 ok'
}
finally {
    Stop-Fake $fakeProc
    Post-J '/api/loop/stop' '验收收场' | Out-Null
    foreach ($c in $cast) { Post-J '/api/driver/detach' @{ id = $c.id } | Out-Null }
    foreach ($c in $cast) { Post-J '/api/stage/leave' @{ id = $c.id } | Out-Null }
}

Write-Host ''
if ($fails -eq 0) { Write-Host '全部检查通过' -ForegroundColor Green }
else { Write-Host ("{0} 项检查未通过" -f $fails) -ForegroundColor Red; exit 1 }
