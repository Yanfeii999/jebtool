# Zabbix API 7.x. Reconcile links without replacing unrelated groups/templates.
function Invoke-JebZabbix($Config,$Method,$Params) {
    if (!$Config.Url){throw 'Nhập địa chỉ Zabbix.'}
    if (!$Config.Token){throw 'Nhập API token Zabbix.'}
    $url=$Config.Url.TrimEnd('/')
    if (!$url.EndsWith('api_jsonrpc.php')) {$url+='/api_jsonrpc.php'}
    $r=Invoke-JebJson $url @{Authorization="Bearer $($Config.Token)"} @{jsonrpc='2.0';id=1;method=$Method;params=$Params} 18
    if ($r.error) {throw "Zabbix $Method ($($r.error.code)). Kiểm tra quyền và thông số API."}
    if ($r.id -ne 1 -or $null -eq $r.result){throw "Zabbix không trả kết quả cho $Method."}
    $r.result
}
function Get-JebZabbixName([string]$Target) {
    if ($Target -in @('localhost','127.0.0.1','::1')){return $env:COMPUTERNAME}
    if ($Target -notmatch '^[a-zA-Z0-9_.-]{1,128}$' -or [uri]::CheckHostName($Target) -eq 'Unknown'){throw 'Nhập tên máy hoặc địa chỉ IPv4 hợp lệ.'}
    $Target
}
function Sync-JebZabbix($Config) {
    $groups=@(Invoke-JebZabbix $Config 'hostgroup.get' @{filter=@{name=@($Config.Group)};output=@('groupid')})
    $templates=@(Invoke-JebZabbix $Config 'template.get' @{filter=@{host=@($Config.Template)};output=@('templateid')})
    if ($groups.Count -ne 1 -or $templates.Count -ne 1){throw 'Không tìm thấy nhóm hoặc template. Kiểm tra đúng tên và quyền đọc.'}
    $group=@{groupid=$groups[0].groupid}
    $template=@{templateid=$templates[0].templateid}
    foreach($target in $Config.Targets){
        $name=Get-JebZabbixName $target
        $hostsFound=@(Invoke-JebZabbix $Config 'host.get' @{filter=@{host=@($name)};output=@('hostid');selectParentTemplates=@('templateid');selectHostGroups=@('groupid');selectInterfaces=@('type','main')})
        if (!$hostsFound.Count){
            $iface=@{type=1;main=1;useip=0;dns=$name;ip='';port='10050'}
            if ([uri]::CheckHostName($name) -eq 'IPv4') {$iface.useip=1;$iface.ip=$name;$iface.dns=''}
            $added=Invoke-JebZabbix $Config 'host.create' @{host=$name;groups=@($group);templates=@($template);interfaces=@($iface)}
            if (!$added.hostids){throw "Không xác nhận được host $name."}
            "Đã tạo $name"
        } else {
            $found=$hostsFound[0]
            if (!($found.interfaces | Where-Object {$_.type -eq 1 -and $_.main -eq 1})){throw "$name chưa có giao diện agent chính. Kiểm tra trên Zabbix."}
            $link=@{hosts=@(@{hostid=$found.hostid})}
            if ($group.groupid -notin @($found.hostgroups.groupid)) {$link.groups=@($group)}
            if ($template.templateid -notin @($found.parentTemplates.templateid)) {$link.templates=@($template)}
            if ($link.Count -gt 1){
                $updated=Invoke-JebZabbix $Config 'host.massadd' $link
                if (!$updated.hostids){throw "Không xác nhận được liên kết cho $name."}
                "Đã bổ sung liên kết cho $name"
            }else{"Đã cấu hình $name"}
        }
    }
}
function Get-JebProblems($Config,$Rows) {
    $names=@($Config.Targets|ForEach-Object {Get-JebZabbixName $_}|Sort-Object -Unique)
    if (!$names.Count) {throw 'Danh sách máy trống.'}
    $known=@(Invoke-JebZabbix $Config 'host.get' @{filter=@{host=$names};output=@('hostid','host','status')})
    if ($known.Count -ne $names.Count -or @($known|Where-Object {$_.status -ne 0}).Count){throw 'Máy chưa được giám sát hoặc token thiếu quyền đọc.'}
    foreach ($machine in $known) {
        $issues=@(Invoke-JebZabbix $Config 'problem.get' @{hostids=@($machine.hostid);output=@('name','severity','eventid');recent=$false})
        foreach ($issue in $issues) {
            $level=if ([int]$issue.severity -ge 4){'NGUY HIỂM'}else{'Cảnh báo'}
            [void]$Rows.Add(@("Zabbix • $($machine.host) • $($issue.name)","#$( $issue.eventid )","Mức $($issue.severity)",$level,"Xem Problems trên Zabbix"))
        }
        if (!$issues.Count){[void]$Rows.Add(@("Zabbix • $($machine.host)",'Không có sự cố mở','—','Tốt','—'))}
    }
}
function Get-JebAlertDiff($Before,$Rows) {
    $current=@{}
    $changes=@()
    foreach($r in $Rows){
        if ($r[3] -notin 'NGUY HIỂM','Cảnh báo','Tốt'){continue}
        $id=[string]$r[0]
        if ($id.StartsWith('Zabbix • ') -and $r[1] -like '#*') {$id+=" $($r[1])"}
        if ($r[3] -ne 'Tốt') {
            $current[$id]=$r[3]
            if ($Before[$id] -ne $r[3]) {$changes+="$($r[3]) • $id • $($r[1]) • $($r[4])"}
        } elseif ($Before.ContainsKey($id)) {$changes+="Đã phục hồi • $id • $($r[1])"}
    }
    foreach($id in $Before.Keys) {
        if ($id.StartsWith('Zabbix • ') -and !$current.ContainsKey($id)) {$changes+="Đã hết sự cố • $id"}
    }
    @{State=$current;Changes=$changes}
}
function Send-JebMonitorMail($Config,$Lines,$Subject) {
    if (!$Config.Smtp -or !$Config.From -or !$Config.To -or [int]$Config.Port -lt 1 -or [int]$Config.Port -gt 65535){throw 'Nhập máy chủ SMTP, cổng, người gửi và người nhận.'}
    if ($Config.User -and !$Config.Password){throw 'Nhập mật khẩu cho tài khoản SMTP.'}
    $m=[Net.Mail.MailMessage]::new($Config.From,$Config.To)
    $client=[Net.Mail.SmtpClient]::new($Config.Smtp,[int]$Config.Port)
    try {
        $m.SubjectEncoding=$m.BodyEncoding=[Text.Encoding]::UTF8
        $m.Subject="[Jebtool] $Subject - $env:COMPUTERNAME"
        $m.Body=@((Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'),'',($Lines -join [Environment]::NewLine)) -join [Environment]::NewLine
        $client.Timeout=18000
        $client.EnableSsl=$true
        if ($Config.User){$client.Credentials=[Net.NetworkCredential]::new($Config.User,$Config.Password)}
        $client.Send($m)
    } finally {$client.Dispose();$m.Dispose()}
}
$script:alertState=@{}
$script:alertScope=''
$script:nextMail=Get-Date
$script:monConfigPath=Join-Path $env:LOCALAPPDATA 'Jebtool\monitor.xml'
[void](Add-Label $tabMonitor "Zabbix 7  •  Máy chủ" 12 510 600 $true 22)
$zUrl=Add-JebText $tabMonitor 'URL Zabbix (HTTPS)' 12 538 300
$zKey=Add-JebText $tabMonitor 'API token' 324 538 292 '' $true
$zGroup=Add-JebText $tabMonitor 'Nhóm máy' 12 588 188 'Windows servers'
$zTemplate=Add-JebText $tabMonitor 'Template' 212 588 230 'Windows by Zabbix agent'
$zSync=Add-Button $tabMonitor 'Tự cấu hình' 454 604 162 32
$zRead=New-Object Windows.Forms.CheckBox
$zRead.SetBounds(12,642,604,24)
$zRead.Text='Lấy sự cố Zabbix cho danh sách máy phía trên khi quét'
$tabMonitor.Controls.Add($zRead)
[void](Add-JebHint $tabMonitor 'Máy cần có Zabbix Agent. Dùng tên máy phân giải được từ Zabbix hoặc IPv4. Chọn nhóm và template đã có. Cổng mặc định 10050.' 12 670 600 38)
[void](Add-Label $tabMonitor 'Email cảnh báo  •  SMTP với STARTTLS' 12 714 600 $true 22)
$mServer=Add-JebText $tabMonitor 'Máy chủ SMTP' 12 740 216
$mPort=Add-JebText $tabMonitor 'Cổng' 238 740 70 '587'
$mFrom=Add-JebText $tabMonitor 'Người gửi' 318 740 298
$mUser=Add-JebText $tabMonitor 'Tài khoản' 12 790 142
$mPwd=Add-JebText $tabMonitor 'Mật khẩu ứng dụng' 164 790 144 '' $true
$mTo=Add-JebText $tabMonitor 'Người nhận' 318 790 298
$mAuto=New-Object Windows.Forms.CheckBox
$mAuto.SetBounds(12,844,604,24)
$mAuto.Text='Gửi email cảnh báo và phục hồi khi tắt chế độ Chạy thử'
$tabMonitor.Controls.Add($mAuto)
$monSave=Add-Button $tabMonitor 'Lưu cấu hình' 12 876 196 34
$mTest=Add-Button $tabMonitor 'Gửi thư thử' 220 876 172 34
$monNote=Add-JebHint $tabMonitor 'Bật Tự quét để nhận cảnh báo khi ứng dụng đang mở. Khóa và mật khẩu lưu bằng DPAPI theo tài khoản Windows.' 12 918 604 52
$monGrid.DefaultCellStyle.WrapMode='True'
$monGrid.AutoSizeRowsMode='AllCells'
$monGrid.Columns[0].FillWeight=140
$monGrid.Columns[4].FillWeight=156
$script:monFields=@{Url=$zUrl;Group=$zGroup;Template=$zTemplate;Smtp=$mServer;Port=$mPort;From=$mFrom;To=$mTo;User=$mUser;Machines=$monHosts;Ports=$monPorts}
function Get-JebMonitorConfig {
    $c=@{Token=$zKey.Text.Trim();Password=$mPwd.Text;Zabbix=$zRead.Checked;Mail=$mAuto.Checked;Interval=$monInterval.SelectedIndex}
    foreach ($k in $script:monFields.Keys) {$c[$k]=$script:monFields[$k].Text.Trim()}
    $c.Targets=@($monHosts.Lines|ForEach-Object {$_.Trim()}|Where-Object {$_}|Sort-Object -Unique)
    return $c
}
function Save-JebMonitorConfig {
    $c=Get-JebMonitorConfig
    foreach($k in 'Token','Password'){
        if ($c[$k]) {$c[$k]=ConvertTo-SecureString $c[$k] -AsPlainText -Force}
    }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:monConfigPath))
    $c|Export-Clixml -LiteralPath $script:monConfigPath -ErrorAction Stop
    $monNote.Text='Đã lưu cấu hình. Bật Tự quét khi sẵn sàng nhận cảnh báo.'
}
if(Test-Path -LiteralPath $script:monConfigPath){
    try {
        $savedMon=Import-Clixml -LiteralPath $script:monConfigPath -ErrorAction Stop
        foreach ($k in $script:monFields.Keys){$script:monFields[$k].Text=$savedMon[$k]}
        if ($savedMon.Token) {$zKey.Text=[Net.NetworkCredential]::new('',$savedMon.Token).Password}
        if ($savedMon.Password) {$mPwd.Text=[Net.NetworkCredential]::new('',$savedMon.Password).Password}
        $zRead.Checked=$savedMon.Zabbix
        $mAuto.Checked=$savedMon.Mail
        $monInterval.SelectedIndex=$savedMon.Interval
    } catch {$monNote.Text='Không đọc được cấu hình giám sát. Kiểm tra tài khoản Windows.'}
}
$zUrl.Add_TextChanged({$zKey.Clear();$zRead.Checked=$false})
$mServer.Add_TextChanged({$mPwd.Clear();$mAuto.Checked=$false})
$mUser.Add_TextChanged({$mPwd.Clear()})
$monSave.Add_Click({Invoke-JebRead 'Lưu cấu hình' {Save-JebMonitorConfig}})
$script:monitorFunctions=@('Assert-JebEndpoint','Invoke-JebJson','Invoke-JebZabbix','Get-JebZabbixName','Sync-JebZabbix','Get-JebProblems','Get-JebAlertDiff','Send-JebMonitorMail','Get-JebMonLevel','Get-JebMonitorRows')
$zSync.Add_Click({
    $c=Get-JebMonitorConfig
    Invoke-JebAction "Đồng bộ $($c.Targets.Count) máy vào $($c.Url) • $($c.Group) • $($c.Template)" {
        if (!$c.Targets.Count){throw 'Nhập danh sách máy.'}
        $monNote.Text='Đang đồng bộ Zabbix…'
        Start-JebTask 'Zabbix' $c $script:monitorFunctions {param($c) Sync-JebZabbix $c} {
            param($result)
            $monNote.Text=$result -join ' • '
            Write-Log $monNote.Text 'Green'
            $zRead.Checked=$true
        } {param($msg) $monNote.Text=$msg;Write-Log $msg 'Red'}
    }
})
$mTest.Add_Click({
    $c=Get-JebMonitorConfig
    Invoke-JebAction "Gửi thư thử đến $($c.To) qua $($c.Smtp)" {
        $monNote.Text='Đang gửi thư thử…'
        Start-JebTask 'SMTP' $c @('Send-JebMonitorMail') {param($c) Send-JebMonitorMail $c @('Kiểm tra email tiếng Việt từ Jebtool.') 'Thử kết nối'} {
            $monNote.Text='Máy chủ SMTP đã nhận thư thử.'
        } {param($msg) $monNote.Text="SMTP • $msg"}
    }
})
function Invoke-JebMonitorScan([switch]$LocalOnly) {
    if ($script:jebTasks.ContainsKey('Monitor')) {return}
    $c=Get-JebMonitorConfig
    $c.LocalOnly=[bool]$LocalOnly
    $scope=@($c.Url,($c.Targets -join ','),$c.Smtp,$c.To,$c.Zabbix) -join '|'
    if (!$LocalOnly -and $scope -ne $script:alertScope){
        $script:alertScope=$scope
        $script:alertState=@{}
    }
    $c.Before=$script:alertState
    $c.Mail=$c.Mail -and !$chkDry.Checked -and !$LocalOnly -and (Get-Date) -ge $script:nextMail
    $monStatus.Text='Đang đo…'
    Start-JebTask 'Monitor' $c $script:monitorFunctions {
        param($c)
        $rows=Get-JebMonitorRows $c
        $note=''
        $delivered=$false
        $failed=$false
        $state=$c.Before
        if (!$c.LocalOnly -and $c.Zabbix){
            try {Get-JebProblems $c $rows} catch {
                $note="Zabbix • $($_.Exception.Message)"
                [void]$rows.Add(@('Zabbix',$note,'API','Không rõ','Kiểm tra máy chủ và token'))
            }
        }
        if ($c.Mail){
            $diff=Get-JebAlertDiff $c.Before $rows
            if ($note -or !$c.Zabbix) {
                $diff.Changes=@($diff.Changes|Where-Object {$_ -notlike 'Đã hết sự cố • Zabbix *'})
                foreach ($id in $c.Before.Keys){if ($id.StartsWith('Zabbix • ')){$diff.State[$id]=$c.Before[$id]}}
            }
            if ($diff.Changes.Count){
                try {
                    Send-JebMonitorMail $c $diff.Changes 'Thay đổi trạng thái'
                    $state=$diff.State
                    $delivered=$true
                } catch {$note+=" SMTP • $($_.Exception.Message)";$failed=$true}
            }
        }
        [pscustomobject]@{Rows=$rows;Note=$note;Sent=$delivered;Failed=$failed;State=$state}
    } {
        param($result)
        $sample=$result[0]
        $script:alertState=$sample.State
        if ($sample.Failed) {$script:nextMail=(Get-Date).AddMinutes(2)}
        if ($sample.Note){Write-Log $sample.Note 'DarkOrange';$monNote.Text=$sample.Note}
        elseif ($sample.Sent){$monNote.Text='Đã gửi email cập nhật trạng thái.'}
        elseif ($chkDry.Checked -and $mAuto.Checked){$monNote.Text='Chạy thử đang bật. Không gửi thư tự động.'}
        Show-JebMonitorRows $sample.Rows
    } {param($msg) $monStatus.Text="Không đo được • $msg";Write-Log $msg 'Red'}
}
$monInterval.Add_SelectedIndexChanged({$script:MonTimer.Interval=@(30000,60000,300000)[$monInterval.SelectedIndex]})
