Add-Type -AssemblyName System.Net.Http
function Close-JebSession($Session) {
    if (!$Session){return}
    if ($Session.Client){$Session.Client.Dispose()}
    $p=$Session.Process
    if ($p) {
        try {$p.StandardInput.Close();if (!$p.WaitForExit(800)){$p.Kill()}}catch{}
        $p.Dispose()
    }
}
function New-JebSession($Server) {
    $s=@{Sequence=0;Protocol='';SessionId=''}
    if ($Server.url) {
        Assert-JebEndpoint $Server.url
        $s.Url=[string]$Server.url
        $handler=[Net.Http.HttpClientHandler]::new()
        $handler.AllowAutoRedirect=$false
        $s.Client=[Net.Http.HttpClient]::new($handler)
        foreach ($h in $Server.headers.PSObject.Properties) {
            if ($h.Name -in 'Host','Content-Length','MCP-Session-Id','MCP-Protocol-Version','Accept'){throw 'Header MCP không hợp lệ.'}
            $s.Client.DefaultRequestHeaders.Add($h.Name,[string]$h.Value)
        }
        return $s
    }
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $program=[string]$Server.command
    $argv=@($Server.args|Where-Object {$null -ne $_})
    # Do not send JSON configuration to a command interpreter. Use Node directly for npx presets.
    if ($program -in 'cmd','cmd.exe' -and $argv[0] -eq '/c' -and $argv[1] -eq 'npx') {
        $program='npx'
        $argv=@($argv|Select-Object -Skip 2)
    }
    if ($program -eq 'npx'){
        $program=(Get-Command node.exe -CommandType Application -ErrorAction Stop).Source
        $cli=Join-Path ([IO.Path]::GetDirectoryName($program)) 'node_modules\npm\bin\npx-cli.js'
        if (!(Test-Path -LiteralPath $cli)){throw 'Thiếu npx. Kiểm tra Node.js và npm.'}
        $argv=@($cli)+$argv
    }
    $psi.FileName=(Get-Command $program -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
    if ([IO.Path]::GetExtension($psi.FileName) -ne '.exe' -or [IO.Path]::GetFileName($psi.FileName) -in 'cmd.exe','powershell.exe','pwsh.exe'){throw 'Chọn trực tiếp file thực thi của MCP server.'}
    $psi.Arguments=($argv|ForEach-Object {'"'+(([string]$_ -replace '(\\*)"', '$1$1\"') -replace '(\\+)$','$1$1')+'"'}) -join ' '
    $psi.UseShellExecute=$false
    $psi.RedirectStandardInput=$psi.RedirectStandardOutput=$psi.RedirectStandardError=$true
    $psi.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
    foreach ($prop in $Server.env.PSObject.Properties){$psi.EnvironmentVariables[$prop.Name]=[string]$prop.Value}
    $s.Process=[Diagnostics.Process]::Start($psi)
    $s.Drain=$s.Process.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
    return $s
}
function Invoke-JebRpc($Session,$Method,$Params) {
    $notification=$Method -like 'notifications/*'
    $msg=@{jsonrpc='2.0';method=$Method;params=$Params}
    if (!$notification){$Session.Sequence++;$msg.id=$Session.Sequence}
    $json=$msg|ConvertTo-Json -Depth 32 -Compress
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $response=$request=$null
    $buffer=''
    $sse=$false
    try {
        if ($Session.Client) {
            $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Post,[string]$Session.Url)
            $request.Content=[Net.Http.StringContent]::new($json,[Text.Encoding]::UTF8,'application/json')
            $request.Headers.Add('Accept','application/json, text/event-stream')
            if ($Session.SessionId){$request.Headers.Add('MCP-Session-Id',[string]$Session.SessionId)}
            if ($Session.Protocol){$request.Headers.Add('MCP-Protocol-Version',[string]$Session.Protocol)}
            $task=$Session.Client.SendAsync($request,[Net.Http.HttpCompletionOption]::ResponseHeadersRead)
            if (!$task.Wait(30000)){throw 'MCP hết thời gian kết nối.'}
            $response=$task.Result
            if (!$response.IsSuccessStatusCode){throw "MCP HTTP $([int]$response.StatusCode). Kiểm tra quyền hoặc kết nối lại."}
            if ($Method -eq 'initialize' -and $response.Headers.Contains('MCP-Session-Id')){
                $Session.SessionId=[string]($response.Headers.GetValues('MCP-Session-Id')|Select-Object -First 1)
            }
            if ($notification){return}
            $reader=[IO.StreamReader]::new($response.Content.ReadAsStreamAsync().Result,[Text.Encoding]::UTF8)
            $sse=$response.Content.Headers.ContentType.MediaType -eq 'text/event-stream'
            $buffer=''
        } else {
            $bytes=[Text.Encoding]::UTF8.GetBytes($json+[char]10)
            $stream=$Session.Process.StandardInput.BaseStream
            $stream.Write($bytes,0,$bytes.Length)
            $stream.Flush()
            if ($notification){return}
            $reader=$Session.Process.StandardOutput
        }
        while ($timer.ElapsedMilliseconds -lt 45000){
            $remain=[Math]::Max(1,[int](45000-$timer.ElapsedMilliseconds))
            if ($Session.Client -and !$sse){
                $task=$reader.ReadToEndAsync()
            } else {$task=$reader.ReadLineAsync()}
            if (!$task.Wait($remain)){break}
            if ($null -eq $task.Result){throw 'MCP đã đóng kết nối.'}
            $line=$task.Result
            if ($line.Length+$buffer.Length -gt 4194304){throw 'Phản hồi MCP quá lớn.'}
            if ($sse){
                if ($line -match '^data: ?(.*)$'){$buffer+=$Matches[1]+[char]10}
                if ($line -or !$buffer){continue}
                $line=$buffer
                $buffer=''
            }
            if (!$line.Trim() -and !$Session.Client){continue}
            $obj=$line|ConvertFrom-Json -ErrorAction Stop
            if ($obj.jsonrpc -ne '2.0'){throw 'Phản hồi không đúng JSON-RPC 2.0.'}
            if ($obj.id -ne $msg.id -or $obj.method) {
                if ($Session.Client -and !$sse){throw 'Phản hồi sai mã yêu cầu.'}
                continue
            }
            if ($obj.error){throw "MCP $Method • $($obj.error.code) $($obj.error.message)"}
            if ($null -eq $obj.result){throw 'Phản hồi MCP thiếu result.'}
            return $obj.result
        }
        throw 'MCP không trả lời kịp. Hãy kết nối lại.'
    } finally {
        if ($response){$response.Dispose()}
        if ($request){$request.Dispose()}
    }
}

function Connect-JebSession($Server) {
    $s=New-JebSession $Server
    try {
        $versions=@('2025-11-25','2025-06-18','2025-03-26','2024-11-05')
        $init=Invoke-JebRpc $s 'initialize' @{protocolVersion=$versions[0];clientInfo=@{name='Jebtool';version='1.1.0'};capabilities=@{}}
        if ($init.protocolVersion -notin $versions){throw 'Phiên bản MCP không được hỗ trợ.'}
        $s.Protocol=$init.protocolVersion
        Invoke-JebRpc $s 'notifications/initialized' @{}
        $tools=@()
        $params=@{}
        $pages=0
        do {
            if (++$pages -gt 40){throw 'Máy chủ trả quá nhiều trang.'}
            $list=Invoke-JebRpc $s 'tools/list' $params
            if ($null -eq $list.tools){throw 'Máy chủ không có danh sách tools.'}
            $tools+=@($list.tools)
            $params=@{cursor=$list.nextCursor}
        } while ($list.nextCursor)
        $s.Tools=$tools
        return $s
    } catch {Close-JebSession $s;throw}
}
$script:rpcFunctions=@('Assert-JebEndpoint','Close-JebSession','New-JebSession','Invoke-JebRpc','Connect-JebSession')
function Set-JebRpcBusy([bool]$Running){
    foreach ($c in $btnMcpConnect,$btnMcpCall,$script:mcpServerName,$script:mcpConfigBox,$btnMcpAddPreset){$c.Enabled=!$Running}
}
function Reset-JebRpc {
    Close-JebSession $script:rpcSession
    $script:rpcSession=$null
    $script:mcpToolList.Items.Clear()
    $script:McpTools=@()
}
$rpcError={
    param($msg)
    Reset-JebRpc
    Set-JebRpcBusy $false
    $script:mcpResult.Text=$msg
    Write-Log 'MCP chưa hoàn tất. Xem chi tiết tại AI & MCP.' 'DarkOrange'
}
$script:mcpServerName.Add_TextChanged({Reset-JebRpc})
$script:mcpConfigBox.Add_TextChanged({Reset-JebRpc})
$btnMcpConnect.Add_Click({
    Invoke-JebRead 'Kết nối MCP' {
        $cfg=$script:mcpConfigBox.Text|ConvertFrom-Json -ErrorAction Stop
        $name=$script:mcpServerName.Text.Trim()
        $server=$cfg.mcpServers.$name
        if (!$server){throw 'Chọn máy chủ có trong cấu hình.'}
        if (!$server.url -and !($JebDesktop -and $server.command -eq $JebDesktop -and $server.args.Count -eq 1 -and $server.args[0] -eq '--mcp-server')){
            if (!(Confirm-Msg "Khởi chạy MCP cục bộ với quyền của Jebtool? Kiểm tra gói và tham số trước khi đồng ý. $($server.command) $($server.args -join ' ')" 'Kết nối MCP' 'Warning')){return}
        }
        Reset-JebRpc
        $script:mcpResult.Text='Đang kết nối…'
        Set-JebRpcBusy $true
        Start-JebTask 'MCP' $server $script:rpcFunctions {param($server) Add-Type -AssemblyName System.Net.Http;Connect-JebSession $server} {
            param($res)
            $script:rpcSession=$res[0]
            $script:McpTools=$script:rpcSession.Tools
            if($script:mcpTabs){$script:mcpTabs.SelectedIndex=1}
            foreach($tool in $script:McpTools){[void]$script:mcpToolList.Items.Add("$($tool.name) • $($tool.description)")}
            if ($script:McpTools.Count){$script:mcpToolList.SelectedIndex=0}
            $script:mcpResult.Text="Đã kết nối • $($script:McpTools.Count) công cụ • MCP $($script:rpcSession.Protocol)"
            Set-JebRpcBusy $false
        } $rpcError
    }
})
$btnMcpCall.Add_Click({
    Invoke-JebRead 'Gọi công cụ MCP' {
        if (!$script:rpcSession -or $script:mcpToolList.SelectedIndex -lt 0){throw 'Kết nối và chọn công cụ trước.'}
        $tool=$script:McpTools[$script:mcpToolList.SelectedIndex]
        $raw=$script:mcpArgs.Text.Trim()
        if (!$raw.StartsWith('{')){throw 'Tham số phải là đối tượng JSON.'}
        $arguments=$raw|ConvertFrom-Json -ErrorAction Stop
        $decision=Invoke-JebJevGate $tool.name $raw
        if ($decision -eq 'block'){throw 'Jev đã chặn thao tác này.'}
        if ($decision -ne 'allow' -and !(Confirm-Msg "Gọi $($tool.name) trên $($script:mcpServerName.Text) với tham số $raw ?" 'Xác nhận MCP' 'Warning')){return}
        Set-JebRpcBusy $true
        $script:mcpResult.Text='Đang gọi…'
        Start-JebTask 'MCP' @{Session=$script:rpcSession;Params=@{name=$tool.name;arguments=$arguments}} $script:rpcFunctions {
            param($r)
            Invoke-JebRpc $r.Session 'tools/call' $r.Params
        } {
            param($res)
            Set-JebRpcBusy $false
            $answer=$res[0]
            $content=($answer.content|ForEach-Object {$_.text}) -join [Environment]::NewLine
            if (!$content){$content=$answer|ConvertTo-Json -Depth 20}
            if ($answer.isError){$content="Lỗi công cụ • $content"}
            $script:mcpResult.Text=$content
        } $rpcError
    }
})
$form.Add_FormClosed({Close-JebSession $script:rpcSession})
