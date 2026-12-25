# All WinForms interactions stay on the original STA thread.
$script:jebTasks=@{}
$script:jobTimer=New-Object Windows.Forms.Timer
$jobTimer.Interval=120
function Start-JebTask($Name,$Request,[string[]]$Functions,[scriptblock]$Work,[scriptblock]$Done,[scriptblock]$Failed){
    if ($script:jebTasks.ContainsKey($Name)){throw "Đang xử lý $Name."}
    $state=[Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach($fn in $Functions){
        $definition=(Get-Command $fn -CommandType Function -ErrorAction Stop).Definition
        $state.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new($fn,$definition))
    }
    $ps=[PowerShell]::Create($state)
    try {
        [void]$ps.AddScript('$ErrorActionPreference="Stop"').AddStatement().AddScript($Work.ToString()).AddArgument($Request)
        $handle=$ps.BeginInvoke()
        $script:jebTasks[$Name]=@{Shell=$ps;Handle=$handle;Done=$Done;Failed=$Failed}
        $script:jobTimer.Start()
    } catch {$ps.Dispose();throw}
}
function Receive-JebTasks {
    foreach($key in @($script:jebTasks.Keys)){
        $job=$script:jebTasks[$key]
        if (!$job.Handle.IsCompleted) {continue}
        $script:jebTasks.Remove($key)
        try {
            $result=$job.Shell.EndInvoke($job.Handle)
            if ($job.Shell.HadErrors){throw $job.Shell.Streams.Error[0]}
            & $job.Done $result
        } catch { & $job.Failed $_.Exception.GetBaseException().Message }
        finally {$job.Shell.Dispose()}
    }
    if (!$script:jebTasks.Count){$script:jobTimer.Stop()}
}
$jobTimer.Add_Tick({Receive-JebTasks})
$form.Add_FormClosed({
    $script:jobTimer.Dispose()
    foreach ($job in $script:jebTasks.Values) {
        try {$job.Shell.Stop()} catch {}
        $job.Shell.Dispose()
    }
})
function Assert-JebEndpoint([string]$Url) {
    $u=$null
    if (![uri]::TryCreate($Url,[UriKind]::Absolute,[ref]$u) -or $u.UserInfo -or $u.Fragment -or
        ($u.Scheme -ne 'https' -and !($u.IsLoopback -and $u.Scheme -eq 'http'))) {
        throw 'Dùng HTTPS cho máy chủ từ xa, HTTP chỉ dùng cho localhost.'
    }
}
function Invoke-JebJson($Url,$Headers,$Body,$Timeout=45) {
    Assert-JebEndpoint $Url
    $params=@{Uri=$Url;Headers=$Headers;UseBasicParsing=$true;TimeoutSec=$Timeout;MaximumRedirection=0;ErrorAction='Stop'}
    if ($null -ne $Body){
        $params.Method='POST'
        $params.ContentType='application/json; charset=utf-8'
        $params.Body=[Text.Encoding]::UTF8.GetBytes(($Body|ConvertTo-Json -Depth 30 -Compress))
    }
    try {
        $resp=Invoke-WebRequest @params
        $bytes=$resp.RawContentStream.ToArray()
        $json=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
        if (!$json.Trim()) {throw 'Empty response'}
        return ($json|ConvertFrom-Json -ErrorAction Stop)
    } catch {
        $status=if ($_.Exception.Response){[int]$_.Exception.Response.StatusCode}else{0}
        switch ($status) {
            400 {throw 'HTTP 400. Kiểm tra model và dữ liệu gửi.'}
            401 {throw 'HTTP 401. Kiểm tra khóa truy cập.'}
            403 {throw 'HTTP 403. Tài khoản thiếu quyền.'}
            404 {throw 'HTTP 404. Kiểm tra endpoint hoặc model.'}
            429 {throw 'HTTP 429. Đã đạt giới hạn, thử lại sau.'}
            0 {throw 'Không đọc được phản hồi. Kiểm tra mạng, TLS và định dạng JSON.'}
            default {throw "Máy chủ trả HTTP $status."}
        }
    }
}
