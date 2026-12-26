param([string]$Exe = "$PSScriptRoot\..\native\target\release\jebtool.exe")
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$root=(Resolve-Path "$PSScriptRoot\..").Path
$JebDesktop=(Resolve-Path $Exe).Path
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile("$root\Jebtool.ps1",[ref]$tokens,[ref]$errors)
if ($errors){throw $errors[0]}
# Unit harness for the individual panels. No domain changes, user profiles, or external API calls.
$functions='Update-JebOuLayout','Add-Label','Add-Button','Add-JebText','Add-JebCombo','Add-JebHint','Set-JebRows','Add-JebGrid','Get-JebMonLevel','Get-JebMonitorRows','Get-JebRdpAddress','Add-JebChatBubble','Get-JebAiCatalog','Set-JebAiModels','Show-JebAiPanel','Update-JebMcpAgentConfig','Update-JebMcpServerList'
foreach ($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $functions},$false)){
    . ([scriptblock]::Create($f.Extent.Text))
}
function Assert-Jeb($ok,$message) {if (!$ok){throw $message}}
function Assert-Rejected([scriptblock]$Run){try{& $Run}catch{return};throw "Expected rejection $Run"}
function Write-Log($Msg,$Color){Write-Host "Log $Msg"}
function Show-Msg($Msg){throw $Msg}
function Invoke-JebRead($Summary,$Action){ & $Action }
function Confirm-Msg {return $true}
function Invoke-JebJevGate {return 'ask'}
function Wait-JebTasks {
    $time=[Diagnostics.Stopwatch]::StartNew()
    while($script:jebTasks.Count -and $time.ElapsedMilliseconds -lt 20000){Receive-JebTasks;Start-Sleep -Milliseconds 40}
    Assert-Jeb (!$script:jebTasks.Count) 'worker timeout'
}
$fontMain=[Drawing.Font]::new('Segoe UI',9.5)
$fontBold=[Drawing.Font]::new('Segoe UI',9.5,[Drawing.FontStyle]::Bold)
$fontSmall=[Drawing.Font]::new('Segoe UI',8.5)
$form=[Windows.Forms.Form]::new()
$tabs=[Windows.Forms.TabControl]::new()
$tabOU=[Windows.Forms.TabPage]::new()
$other=[Windows.Forms.TabPage]::new()
$tabs.TabPages.Add($tabOU)
$tabs.TabPages.Add($other)
$tabs.CreateControl()
$grpTree=[Windows.Forms.GroupBox]::new()
$grpTree.SetBounds(820,52,272,468)
$pnlContentHost=[Windows.Forms.Panel]::new()
$pnlContentHost.Left=176
foreach($page in @($tabOU,$other,$tabOU)){
    $tabs.SelectedTab=$page
    Update-JebOuLayout
    if($page -eq $tabOU){Assert-Jeb ($grpTree.Visible -and $pnlContentHost.Width -eq 636) 'OU layout'}
    else{Assert-Jeb (!$grpTree.Visible -and $pnlContentHost.Right -eq $grpTree.Right) 'other tabs use full width'}
}
$tabDns=[Windows.Forms.TabPage]::new()
$tabAi=[Windows.Forms.TabPage]::new()
$tabMonitor=[Windows.Forms.TabPage]::new()
foreach($tab in $tabDns,$tabAi,$tabMonitor){$tab.Size=[Drawing.Size]::new(634,465)}
. "$root\modules\Workers.ps1"
. "$root\modules\Dns.ps1"
$entry=ConvertTo-JebDnsInput A www '192.0.2.65' 300
Assert-Jeb ($entry.Ttl.TotalSeconds -eq 300) 'TTL'
Assert-Rejected {ConvertTo-JebDnsInput A www '999.8.8.8' 300}
Assert-Rejected {ConvertTo-JebDnsInput AAAA www '1.2.3.4' 300}
Assert-Rejected {ConvertTo-JebDnsInput TXT www 'hello' 0}
function Test-JebModule {return $true}
function Get-DnsServerResourceRecord {
    foreach($ip in '192.0.2.22','192.0.2.11'){
        $record=[pscustomobject]@{HostName='www';RecordType='A';RecordData=@{IPv4Address=$ip};TimeToLive=[TimeSpan]::FromSeconds(300)}
        $record|Add-Member -MemberType ScriptMethod -Name Clone -Value {
            [pscustomobject]@{HostName=$this.HostName;RecordType='A';RecordData=$this.RecordData.Clone();TimeToLive=$this.TimeToLive}
        }
        $record
    }
}
function Invoke-JebAction($Summary,$Action){& $Action}
function Set-DnsServerResourceRecord($ZoneName,$OldInputObject,$NewInputObject){
    $script:oldIp=$OldInputObject.RecordData.IPv4Address
    $script:newIp=$NewInputObject.RecordData.IPv4Address.ToString()
}
function Add-DnsServerResourceRecord($ZoneName,$Name,$TimeToLive,[switch]$MX,$MailExchange,$Preference){
    $script:mxCheck=$MX -and $MailExchange -eq 'mail.example.test.' -and $Preference -eq 20
}
function Remove-DnsServerResourceRecord($ZoneName,$InputObject,[switch]$Force){$script:removed+=@($InputObject.RecordData.IPv4Address)}
$dnsZone.Text='example.test'
Update-JebDnsRecords
Assert-Jeb ($dnsGrid.Rows.Count -eq 2) 'DNS rows'
$dnsQuery.Text='192.0.2.11'
Assert-Jeb ($dnsGrid.Rows.Count -eq 1) 'DNS filter'
$dnsGrid.Rows[0].Selected=$true
Assert-Jeb ((Get-JebSelectedRecord).Raw.RecordData.IPv4Address -eq '192.0.2.11') 'DNS selection'
$btnDnsDelete.PerformClick()
Assert-Jeb ($script:removed.Count -eq 1 -and $script:removed[0] -eq '192.0.2.11') 'single DNS deletion'
$dnsGrid.Rows[0].Selected=$true
$dnsEdit.PerformClick()
$dnsValue.Text='192.0.2.12'
$btnDnsAdd.PerformClick()
Assert-Jeb ($script:oldIp -eq '192.0.2.11' -and $script:newIp -eq '192.0.2.12') 'DNS edit'
$dnsType.Text='MX'
$dnsPriority.Text='20'
$dnsValue.Text='mail.example.test'
$btnDnsAdd.PerformClick()
Assert-Jeb $script:mxCheck 'MX add'
Assert-Rejected {Get-JebRdpAddress 'bad.example /admin'}
Assert-Jeb ((Get-JebRdpAddress '::1') -eq '[::1]') 'RDP IPv6'
Write-Host 'PASS DNS and RDP'
$source=$ast.Extent.Text
function Get-JebPanelSetup($Begin,$End){
    $i=$source.IndexOf($Begin,[StringComparison]::Ordinal)
    $j=$source.IndexOf($End,$i,[StringComparison]::Ordinal)
    return [scriptblock]::Create($source.Substring($i,$j-$i))
}
. (Get-JebPanelSetup '$script:monHosts = New-Object' 'function Get-JebMonLevel')
$env:LOCALAPPDATA=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
. "$root\modules\Monitoring.ps1"
$rows=[Collections.ArrayList]::new()
[void]$rows.Add(@('CPU','90%','85%','Cảnh báo','Kiểm tra'))
$alert=Get-JebAlertDiff @{} $rows
Assert-Jeb ($alert.Changes.Count -eq 1) 'initial alert'
Assert-Jeb ((Get-JebAlertDiff $alert.State $rows).Changes.Count -eq 0) 'duplicate mail'
$rows[0][3]='Tốt'
Assert-Jeb ((Get-JebAlertDiff $alert.State $rows).Changes.Count -eq 1) 'recovery'
function Invoke-JebZabbix($Config,$Method,$Params){
    switch ($Method){
        'hostgroup.get' {@{groupid='1'}}
        'template.get' {@{templateid='3'}}
        'host.get' {if ($script:created){[pscustomobject]@{hostid=8;interfaces=@(@{type=1;main=1});parentTemplates=@(@{templateid='3'});hostgroups=@(@{groupid='1'})}}}
        'host.create' {$script:created++;@{hostids=@('8')}}
        default {throw "unexpected Zabbix $Method"}
    }
}
$cfg=Get-JebMonitorConfig
$null=Sync-JebZabbix $cfg
$null=Sync-JebZabbix $cfg
Assert-Jeb ($script:created -eq 1) 'host idempotency'
$chkDry=@{Checked=$true}
function Show-JebMonitorRows($rows) {$script:resultRows=$rows}
Invoke-JebMonitorScan -LocalOnly
Wait-JebTasks

Assert-Jeb ($script:resultRows.Count -gt 1 -and $script:resultRows[0][0] -like '*CPU*') 'empty measurements'
Write-Host "PASS Zabbix mock, mail transition, live measurement rows $($script:resultRows.Count) $($script:resultRows[0][0])"
$script:AiHistory=[Collections.ArrayList]::new()
. (Get-JebPanelSetup '$pnlAiLeft = New-Object' 'function Show-JebAiPanel')
$script:chatRoot=Join-Path $env:TEMP ([guid]::NewGuid().ToString())
. "$root\modules\Ai.ps1"
. (Get-JebPanelSetup '$btnAiNew.Add_Click({' '$btnAiSettings.Add_Click(')
Add-JebChatBubble 'Jebtool AI' "### DHCP`r`n**Địa chỉ** 95% + 10.0.0.1"
Assert-Jeb ($aiChatBox.Text.Contains('Địa chỉ 95% + 10.0.0.1') -and !$aiChatBox.Text.Contains('**') -and !$aiChatBox.Text.Contains('###')) 'Markdown rendering'
Add-JebChatBubble 'Jebtool AI' "| Thiết bị | Cổng |`n|---|:---:|`n| Cisco | 24 |"
Assert-Jeb ($aiChatBox.Text.Contains('Cổng: 24') -and !$aiChatBox.Text.Contains('|---')) 'readable table'
Update-JebChoices
Assert-Jeb ($aiChoices.Items.Count -ge 3) 'model list'
$choice=$aiChoices.Items[1]
$choice.PerformClick()
Assert-Jeb ($aiModelQuick.Text -eq $choice.Text -and $aiPicker.Text.Contains($choice.Text)) 'model selection'
Assert-Jeb ((Read-JebChatFile "$root\modules\topics.json").Contains('DNS')) 'document input'
Assert-Jeb ($btnAiAttach.Right -lt $aiInput.Left -and $aiInput.Right -lt $aiPicker.Left -and !$btnAiSend.Visible) 'composer layout'
$btnAiNew.PerformClick()
Add-Type -AssemblyName System.IO.Compression.FileSystem
$doc=Join-Path ([IO.Path]::GetTempPath()) (([guid]::NewGuid().ToString())+'.docx')
try{
    $z=[IO.Compression.ZipFile]::Open($doc,'Create')
    $w=[IO.StreamWriter]::new($z.CreateEntry('word/document.xml').Open())
    $w.Write('<w:document xmlns:w="urn:word"><w:p><w:t>DNS nội bộ</w:t></w:p></w:document>')
    $w.Dispose();$z.Dispose()
    Assert-Jeb ((Read-JebChatFile $doc) -eq 'DNS nội bộ') 'Word import'
}finally{[IO.File]::Delete($doc)}
if($env:JEBTOOL_LAYOUT_PREVIEW -eq '1' -and (Test-Path "$root\artifacts\checks\composer.png")){
    $env:JEBTOOL_PUBLIC_EXE=(Resolve-Path "$root\artifacts\Jebtool\Jebtool.exe").Path
    $ocr=Read-JebChatFile "$root\artifacts\checks\composer.png"
    Assert-Jeb ($ocr -match 'DHCP|JEBTOOL|Windows') 'OCR from bundled EXE'
    Write-Host 'PASS OCR via chat attachment'
}
foreach($icon in ($navButtons+@($btnAiAttach,$aiPicker))){
    [Windows.Forms.Control].GetMethod('OnMouseEnter',[Reflection.BindingFlags]'NonPublic,Instance').Invoke($icon,@([EventArgs]::Empty))
    Assert-Jeb ($motion.ContainsKey($icon)) 'hover trigger'
}
for($stepTest=0;$stepTest -lt 14;$stepTest++){
    [Windows.Forms.Timer].GetMethod('OnTick',[Reflection.BindingFlags]'NonPublic,Instance').Invoke($gearTimer,@([EventArgs]::Empty))
}
Assert-Jeb (!$motion.Count -and !$gearTimer.Enabled) 'animation finishes'
$foldButton.PerformClick()
Assert-Jeb ($folded -and !$btnAiSettings.Text -and $pnlAiLeft.Width -eq 50) 'collapsed icons'
$foldButton.PerformClick()
Assert-Jeb (!$folded -and $btnAiSettings.Text) 'expanded labels'
Save-JebTurn 'DNS là gì?' 'Tên miền' ''
Save-JebTurn 'Tiếp' 'Bản ghi A' ''
$previousUrl=$aiBaseUrl.Text
$aiBaseUrl.Text='https://test.invalid/v1'
Assert-Jeb (!$aiRecent.Items.Count) 'provider isolation'
$aiBaseUrl.Text=$previousUrl
Reset-JebThread
Update-JebThreads
Assert-Jeb ($aiRecent.Items.Count -eq 1) 'one thread'
$aiRecent.SelectedIndex=0
Open-JebThread
Assert-Jeb ($AiHistory.Count -eq 4 -and $aiChatBox.Text.Contains('Bản ghi A')) 'thread reload'
Remove-JebThread
Assert-Jeb (!$aiRecent.Items.Count) 'thread deletion'
$tabAi.Width=910
Resize-JebChat
Assert-Jeb ($aiInput.Width -gt 300 -and $aiInput.BorderStyle -eq 'None' -and $btnAiAttach.Width -ge 36 -and $aiPicker.Width -eq ([Windows.Forms.TextRenderer]::MeasureText($aiPicker.Text,$aiPicker.Font).Width+10)) 'wide chat composer'
if($env:JEBTOOL_LAYOUT_PREVIEW -eq '1'){
    $aiStream.Logo=[Drawing.Icon]::ExtractAssociatedIcon($JebDesktop)
    Save-JebTurn 'DHCP là gì?' 'DHCP cấp địa chỉ IP.' ''
    $aiModelQuick.Text='openai/gpt-oss-120b'
    Add-JebChatBubble 'Bạn' 'DHCP là gì?'
    Add-JebChatBubble 'Jebtool AI' "DHCP cấp địa chỉ IP tự động cho thiết bị trong mạng.`r`n`r`n**Ví dụ**: máy khách nhận IP, gateway và DNS."
    Assert-Jeb ($aiStream.Controls[0].Controls[0].Text -eq 'DHCP là gì?' -and $aiStream.Controls[1].Controls[0].Text.Contains('DNS.')) 'bubble text'
    $preview=[Windows.Forms.Form]::new()
    $preview.ClientSize=[Drawing.Size]::new(910,($pnlAiChat.Height+36))
    $preview.Controls.Add($pnlAiLeft)
    $preview.Controls.Add($pnlAiChat)
    Resize-JebChat
    $preview.Show()
    $btnAiClear.Focus()|Out-Null
    [Windows.Forms.Application]::DoEvents()
    $bitmap=[Drawing.Bitmap]::new(910,$preview.ClientSize.Height)
    try{
        Add-Type -Namespace JebTests -Name Snapshot -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dest, uint flags);'
        $graphics=[Drawing.Graphics]::FromImage($bitmap)
        $dc=$graphics.GetHdc()
        try{[void][JebTests.Snapshot]::PrintWindow($preview.Handle,$dc,3)}finally{$graphics.ReleaseHdc($dc);$graphics.Dispose()}
        [void][IO.Directory]::CreateDirectory("$root\artifacts\checks")
        $bitmap.Save("$root\artifacts\checks\composer.png",[Drawing.Imaging.ImageFormat]::Png)
    }finally{$bitmap.Dispose();$tabAi.Controls.Add($pnlAiLeft);$tabAi.Controls.Add($pnlAiChat);$preview.Close()}
    Remove-JebThread
}
$btnAiNew.PerformClick()
Add-JebChatBubble 'Jebtool AI' (('DHCP máy chủ cấp phát địa chỉ IP. '*120))
Assert-Jeb ($aiStream.Controls[0].Height -gt 300) 'wrapped long reply'
$btnAiNew.PerformClick()
$aiInput.Text='DNS'
$aiInput.SelectionStart=3
$keyMethod=[Windows.Forms.Control].GetMethod('OnKeyDown',[Reflection.BindingFlags]'NonPublic,Instance')
$shiftKey=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Enter -bor [Windows.Forms.Keys]::Shift)
$keyMethod.Invoke($aiInput,@($shiftKey))
Assert-Jeb ($aiInput.Text.Contains([char]10) -and !$aiChatBox.TextLength) 'Shift+Enter newline'
$aiInput.Clear()
$modelBefore=$aiModelQuick.Text
$sample.PerformClick()
Assert-Jeb ($aiInput.Text -eq $sample.Text -and $aiModelQuick.Text -eq $modelBefore -and $aiPicker.Width -gt 30) 'prompt preserves model'
$aiInput.Text='Viết bài thơ về bóng đá DNS'
$keyMethod.Invoke($aiInput,@([Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Enter)))
Assert-Jeb ($aiChatBox.Text.Contains($script:JebPolicy.refusal) -and !$script:jebTasks.ContainsKey('AI')) 'offline topic rejection before key'
Assert-Jeb ($aiStream.Visible -and !$aiWelcome.Visible) 'conversation shown'
$btnAiNew.PerformClick()
Assert-Jeb ($aiWelcome.Visible -and !$aiStream.Visible -and $aiModelQuick.Text -eq $modelBefore) 'new chat restores prompts'
Assert-Jeb ((Find-JebTopic 'Cấu hình DHCP trên Windows Server' @()).title -eq 'DHCP') 'DHCP scope'
Assert-Jeb ((Find-JebTopic 'Cách sửa?' @(@{role='user';content='Lỗi DNS'})).title -eq 'DNS') 'follow up'
$priorGpo=@(@{role='user';content='còn gpo là gì'},@{role='assistant';content='Group Policy'})
foreach($q in 'còn lệnh cập nhật các chính sách','lenh cap nhat chinh sach?','dùng lệnh nào?','áp dụng lại chính sách','gpupdate /force'){
    Assert-Jeb ((Find-JebTopic $q $priorGpo).title -eq 'Group Policy') "GPO follow up $q"
}
Assert-Jeb (!(Find-JebTopic 'cập nhật chính sách bảo hiểm' $priorGpo)) 'unrelated policies'
foreach($prompt in 'xin chào','bạn cho tôi hỏi tổng bao nhiêu chính sách gpo','hỏi con số cụ thể'){
    $aiInput.Text=$prompt
    Start-JebAi 'Chat'
    Assert-Jeb (!$aiInput.Text -and $AiHistory[-1].content.StartsWith($(if($prompt -eq 'xin chào'){'Chào bạn'}else{'Jebtool có 50'}))) $prompt
}
Remove-JebThread
$aiInput.Text='vậy mail enable là j'
Start-JebAi 'Chat'
Assert-Jeb ($AiHistory[-1].content.Contains('hộp thư')) 'MailEnable answer'
Assert-Jeb ((Find-JebTopic 'cấu hình sao?' $AiHistory).title -eq 'MailEnable') 'mail context'
Remove-JebThread
Write-Host 'PASS GPO and MailEnable follow-ups and local answers'
$chain=$priorGpo+@(1..5|ForEach-Object {@{role='user';content='Ví dụ'}})
Assert-Jeb ((Find-JebTopic 'Cấu hình như thế nào?' $chain).title -eq 'Group Policy') 'long context'
Assert-Jeb ((Find-JebTopic "GPO nào áp dụng? [Tài liệu] DNS DHCP" @()).title -eq 'Group Policy') 'question before file'
Assert-Jeb ((Find-JebTopic "Giải thích [Tài liệu] giám sát hệ thống bằng Performance Monitor" @()).title -eq 'Windows Server') 'document only'
Assert-Jeb ((Find-JebTopic 'Tạo user hàng loạt' @()).title -eq 'Active Directory') 'user creation'
Assert-Jeb ((Find-JebTopic 'chia se thu muc va han ngach' @()).title -eq 'SMB') 'quota'
Assert-Jeb (!(Find-JebTopic 'Cách kiểm tra?' @())) 'no invented prior topic'
Assert-Jeb (!(Find-JebTopic 'social media trends' @())) 'no false AD match'
Assert-Jeb ($mcpAgent.Parent -eq $pnlMcp -and !$mcpResult.Parent -and !$jevKey.Parent -and !$mcpServerName.Parent) 'Agent only'
$mcpAgent.Text='Antigravity'
Update-JebMcpAgentConfig
$parsed=$mcpAgentConfig.Text|ConvertFrom-Json
Assert-Jeb ($parsed.mcpServers.jebtool.command -eq $JebDesktop -and $parsed.mcpServers.jebtool.args[0] -eq '--mcp-server') 'Antigravity config'
$mcpAgent.Text='Codex'
Update-JebMcpAgentConfig
Assert-Jeb ($mcpAgentConfig.Text.Contains('--mcp-server')) 'agent config'
Add-JebChatBubble 'Bạn' 'Chữ tiếng Việt ồ ờ Đ'
Assert-Jeb ($aiChatBox.Text.Contains('Chữ tiếng Việt ồ ờ Đ')) 'Vietnamese text'
. "$root\modules\Mcp.ps1"
$server=@{command=$JebDesktop;args=@('--mcp-server')}
$s=Connect-JebSession $server
try {
    Assert-Jeb ($s.Tools[0].name -eq 'system_status') 'MCP list'
    $r=Invoke-JebRpc $s 'tools/call' @{name='system_status';arguments=@{}}
    $live=$r.content[0].text|ConvertFrom-Json
    Assert-Jeb ($live.totalBytes -gt 0) 'MCP counters'
    Write-Host "PASS MCP stdio CPU $($live.cpuPercent) RAM $($live.totalBytes)"
} finally { Close-JebSession $s }
$script:mcpServerName.Text='jebtool'
$script:mcpConfigBox.Text=@{mcpServers=@{jebtool=$server}}|ConvertTo-Json -Depth 5
Update-JebMcpServerList
Show-JebAiPanel 'mcp'
$btnMcpConnect.PerformClick()
Wait-JebTasks
Assert-Jeb ($script:McpTools.Count -eq 1) "MCP UI $($script:mcpResult.Text)"
$btnMcpCall.PerformClick()
Wait-JebTasks
Assert-Jeb ($script:mcpResult.Text.Contains('totalBytes')) "MCP call $($script:mcpResult.Text)"
Reset-JebRpc
Write-Host 'PASS WinForms and async MCP'
# Isolated loopback with no customer credentials or outgoing requests.
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port=$listener.LocalEndpoint.Port
$worker=[powershell]::Create()
[void]$worker.AddScript({
    param($listener)
    $ErrorActionPreference='Stop'
    for($i=0;$i -lt 6;$i++){
        $client=$listener.AcceptTcpClient()
        try {
            $stream=$client.GetStream()
            $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::ASCII)
            $headers=@()
            while($line=$reader.ReadLine()){$headers+=$line}
            if ($headers -match '^Expect: 100-continue'){
                $ack=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 100 Continue"+[Environment]::NewLine+[Environment]::NewLine)
                $stream.Write($ack,0,$ack.Length)
            }
            $len=[int](($headers -match 'Content-Length: ')[0].Split(':')[1])
            $buf=[char[]]::new($len)
            [void]$reader.ReadBlock($buf,0,$len)
            $body=(-join $buf)|ConvertFrom-Json
            $type='application/json'
            $status='200 OK'
            $session=''
            if($i -ge 3 -and !($headers -match '^MCP-Session-Id: abc$')){throw 'session missing'}
            if($i -lt 2){
                if (!($headers -match '^Authorization: Bearer fixture$')){throw 'AI authorization missing'}
                if ($body.messages[-1].content -ne 'Jebtool MCP status?'){throw 'AI user message missing'}
                $response='{"choices":[{"message":{"content":"Tiếng Việt • giải thích lỗi máy chủ"}}]}'
            } elseif ($i -eq 2){
                $session="MCP-Session-Id: abc"+[Environment]::NewLine
                $response='{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}}}}'
            } elseif($i -eq 3){
                $status='202 Accepted'
                $response=''
            } elseif($i -eq 4){
                $type='text/event-stream'
                $response=@('data: {"jsonrpc":"2.0","method":"notifications/progress"}','','data: {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"one"}],"nextCursor":"next"}}','','') -join [Environment]::NewLine
            } else {
                if ($body.params.cursor -ne 'next'){throw 'missing cursor'}
                $response='{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"two"}]}}'
            }
            $payload=[Text.Encoding]::UTF8.GetBytes($response)
            $header=@("HTTP/1.1 $status","Content-Type: $type","Content-Length: $($payload.Length)","Connection: close",$session,'') -join [Environment]::NewLine
            $bytes=[Text.Encoding]::ASCII.GetBytes($header)
            $stream.Write($bytes,0,$bytes.Length)
            $stream.Write($payload,0,$payload.Length)
        }finally{$client.Dispose()}
    }
}).AddArgument($listener)
$waiting=$worker.BeginInvoke()
try {
    $req=@{Url="http://127.0.0.1:$port/v1";Action='Chat';Key='fixture';Model='test';Context='test';Text='Jebtool MCP status?';History=@()}
    $reply=Invoke-JebProvider $req
    Assert-Jeb ($reply.Reply -eq 'Tiếng Việt • giải thích lỗi máy chủ') 'UTF-8'
    $aiProvider.SelectedIndex=$aiProvider.Items.Count-1
    $aiBaseUrl.Text=$req.Url
    $aiModelQuick.Text='test'
    $aiKey.Text='fixture'
    $aiInput.Text='Jebtool MCP status?'
    $aiUseMonitor.Checked=$false
    Show-JebAiPanel 'chat'
    $enter=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Enter)
    [Windows.Forms.Control].GetMethod('OnKeyDown',[Reflection.BindingFlags]'NonPublic,Instance').Invoke($aiInput,@($enter))
    Wait-JebTasks
    Assert-Jeb ($script:AiHistory.Count -eq 2) "chat worker $($aiChatBox.Text)"
    $aiBaseUrl.Text='https://example.org'
    Assert-Jeb (!$aiKey.Text -and !$script:AiHistory.Count) 'provider reset'
    Write-Host 'PASS AI JSON/UTF8, WinForms send, credential reset'
    $s=Connect-JebSession @{url="http://127.0.0.1:$port/mcp"}
    Assert-Jeb ($s.Tools.Count -eq 2) 'MCP pages'
    Close-JebSession $s
    $null=$worker.EndInvoke($waiting)
    Write-Host 'PASS HTTP MCP, SSE, session headers and pagination'
} finally {
    $listener.Stop()
    $worker.Dispose()
    $form.Dispose()
}
