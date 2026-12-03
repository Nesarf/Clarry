# fake-llm.ps1 - 一个只为了验收而存在的 OpenAI 兼容端点。
#
# 它不生成任何有意义的话。它存在的理由是：http-llm 这条路径从来没有被执行过一次 ——
# 全部运行记录里的驱动都是 scripted，那个桩不联网、也不产生 token。一段从没跑过的代码
# 在第一次接真模型时最容易炸，所以先让它亮一次，接真模型时就只剩一个变量。
#
# 用 TcpListener 而不是 HttpListener：后者在 Windows 上绑 127.0.0.1 需要先注册 URL ACL，
# 而这个脚本的用法是「起来、用完、关掉」，不该在机器上留下需要清理的副作用。
#
# 用法：
#   & scripts\fake-llm.ps1                     监听 3098，所有请求都答成功
#   & scripts\fake-llm.ps1 -FailFirst 2        前两个请求答 500，用来验错误路径
#   & scripts\fake-llm.ps1 -Log data\fake.jsonl 每次请求记一行（长度、命中的角色）

param(
    [int]$Port = 3098,
    [int]$FailFirst = 0,
    [string]$Log = '',
    [int]$MaxRequests = 0
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# 三个人的台词。区分靠 prompt 里出现的名字：DriverPrompt 写的是角色卡，名字必在里面。
# 一个人一种说话方式，这样读账本时能一眼看出「哪句话是哪一席问出来的」。
$linesByRole = @{
    '爱丽丝' = @(
        @{ kind = 'speak'; targetId = 'bob'; text = '这话你说了一半。剩下那一半，现在说。' }
        @{ kind = 'act'; text = '把剑横在膝上，指节压着鞘口，没抬头。' }
        @{ kind = 'probe'; targetId = 'carol'; text = '你刚才那句唱词，是听来的还是你写的？' }
    )
    '鲍勃' = @(
        @{ kind = 'speak'; targetId = 'alice'; text = '据我观察，这一页的墨色与上一页不一致。' }
        @{ kind = 'act'; text = '翻开册子，用指腹抹了一下页边，停在那里。' }
        @{ kind = 'withhold'; text = '有些事记下来了反而更容易忘。' }
    )
    '卡萝尔' = @(
        @{ kind = 'speak'; targetId = $null; text = '这一句我先唱半段，剩下的等有人问起。' }
        @{ kind = 'reveal'; targetId = 'bob'; text = '你那本册子里有一页是新的，我认得纸。' }
        @{ kind = 'act'; text = '把琴按在怀里，拨了一下又按住弦。' }
    )
}

$fallback = @(
    @{ kind = 'act'; text = '看着屋里其他人，没有先开口。' }
    @{ kind = 'withhold'; text = '这话留在心里没说出来。' }
)

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Host "[fake-llm] 听着 http://127.0.0.1:$Port/chat/completions"
if ($FailFirst -gt 0) { Write-Host "[fake-llm] 前 $FailFirst 个请求会答 500" }
if ($Log) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Log) | Out-Null
    Set-Content -LiteralPath $Log -Value '' -NoNewline
}

$count = 0
$turn = @{}

function Read-HttpRequest($stream) {
    # 全程按字节读，最后统一解码一次。先前的写法是每读到一个 chunk 就 UTF8.GetString
    # 再拼字符串，块边界正好切在一个多字节字符中间时那个字符会变成替换字符，而 HTTP 头
    # 里声明的 Content-Length 是字节数 —— 于是后面的内容整段错位，中文全坏。
    # 小请求永远撞不到这个坑（一个 TCP 包就够了），八KB 的 prompt 撞得到。
    $buffer = New-Object byte[] 8192
    $all = New-Object System.Collections.Generic.List[byte]
    $headerEnd = -1

    while ($headerEnd -lt 0) {
        $n = $stream.Read($buffer, 0, $buffer.Length)
        if ($n -le 0) { return $null }
        for ($i = 0; $i -lt $n; $i++) { $all.Add($buffer[$i]) }

        # 在字节层面找 CRLFCRLF，不先解码
        $scan = $all.ToArray()
        for ($i = 0; $i -le $scan.Length - 4; $i++) {
            if ($scan[$i] -eq 13 -and $scan[$i + 1] -eq 10 -and $scan[$i + 2] -eq 13 -and $scan[$i + 3] -eq 10) {
                $headerEnd = $i
                break
            }
        }
    }

    # HTTP 头是 ASCII，body 是 UTF-8，分开解
    $headerText = [System.Text.Encoding]::ASCII.GetString($all.ToArray(), 0, $headerEnd)
    $length = 0
    foreach ($line in $headerText -split "`r`n") {
        if ($line -match '^(?i)content-length:\s*(\d+)') { $length = [int]$Matches[1] }
    }

    $bodyStart = $headerEnd + 4
    $total = $bodyStart + $length
    while ($all.Count -lt $total) {
        $n = $stream.Read($buffer, 0, $buffer.Length)
        if ($n -le 0) { break }
        for ($i = 0; $i -lt $n; $i++) { $all.Add($buffer[$i]) }
    }

    $bytes = $all.ToArray()
    $bodyLen = [Math]::Min($length, [Math]::Max(0, $bytes.Length - $bodyStart))
    if ($bodyLen -le 0) { return '' }
    return [System.Text.Encoding]::UTF8.GetString($bytes, $bodyStart, $bodyLen)
}

function Send-Response($stream, [int]$code, [string]$payload) {
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
    $reason = if ($code -eq 200) { 'OK' } else { 'Server Error' }
    $head = "HTTP/1.1 $code $reason`r`n" +
            "Content-Type: application/json; charset=utf-8`r`n" +
            "Content-Length: $($bodyBytes.Length)`r`n" +
            "Connection: close`r`n`r`n"
    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($headBytes, 0, $headBytes.Length)
    $stream.Write($bodyBytes, 0, $bodyBytes.Length)
    $stream.Flush()
}

try {
    while ($true) {
        if ($MaxRequests -gt 0 -and $count -ge $MaxRequests) { break }

        $client = $listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $body = Read-HttpRequest $stream
            if ($null -eq $body) { continue }

            $count++
            # System.Text.Json 默认把非 ASCII 转成 \uXXXX，所以直接在原始 body 里找中文名
            # 是找不到的 —— 那里只有转义序列。先解析，再从 messages 的正文里找。
            $text = $body
            try {
                $parsed = $body | ConvertFrom-Json
                $parts = @()
                foreach ($m in $parsed.messages) { if ($m.content) { $parts += [string]$m.content } }
                if ($parts.Count -gt 0) { $text = $parts -join "`n" }
            } catch { }

            $role = 'unknown'
            # 不能「包含就算」：每个人的 prompt 里都写着同席另外两人的名字（peers 那一段），
            # 于是三次匹配全部为真，谁先被遍历到就归谁，台词会串位。自己的名字在 prompt 里
            # 出现两次以上（自我介绍与席位各一次），别人各一次 —— 取次数最多的那个。
            $best = 0
            foreach ($name in $linesByRole.Keys) {
                $n = ([regex]::Matches($text, [regex]::Escape($name))).Count
                if ($n -gt $best) { $best = $n; $role = $name }
            }

            if ($count -le $FailFirst) {
                Send-Response $stream 500 '{"error":{"message":"故意失败的第 ' + $count + ' 个请求"}}'
                Write-Host "[fake-llm] #$count 500"
                continue
            }

            $pool = if ($linesByRole.ContainsKey($role)) { $linesByRole[$role] } else { $fallback }
            $idx = if ($turn.ContainsKey($role)) { $turn[$role] } else { 0 }
            $turn[$role] = ($idx + 1) % $pool.Count

            # 方括号手工补上：PowerShell 的 ConvertTo-Json 会把只有一个元素的数组写成对象，
            # 而 OrderParser 只认数组。用 -AsArray 也行，但那样输出与手工拼的差一层，
            # 出问题时读起来更绕。
            $content = '[' + ($pool[$idx] | ConvertTo-Json -Compress -Depth 6) + ']'

            # usage 要给真实的数字：驱动会把它记进账本，而这一场的意义正在于证明账本里
            # 出现了非零的 token。按正文的字符数估算，与驱动自己那套一致。
            $promptTokens = [int]([math]::Ceiling($text.Length / 4))
            $json = @{
                id = 'fake-' + $count
                object = 'chat.completion'
                model = 'fake-llm'
                choices = @(@{ index = 0; message = @{ role = 'assistant'; content = $content }; finish_reason = 'stop' })
                usage = @{ prompt_tokens = $promptTokens; completion_tokens = 20; prompt_cache_hit_tokens = 0 }
            } | ConvertTo-Json -Depth 8 -Compress

            Send-Response $stream 200 $json
            Write-Host ("[fake-llm] #{0} 200 role={1} promptChars={2} tokens={3}" -f $count, $role, $text.Length, $promptTokens)

            if ($Log) {
                (@{ at = (Get-Date).ToString('o'); n = $count; role = $role; promptChars = $text.Length; promptTokens = $promptTokens } |
                    ConvertTo-Json -Compress) | Add-Content -LiteralPath $Log
            }
        }
        finally {
            $client.Close()
        }
    }
}
finally {
    $listener.Stop()
    Write-Host "[fake-llm] 关了，共答了 $count 个请求"
}
