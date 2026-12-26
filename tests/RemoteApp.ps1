param([string]$Exe="$PSScriptRoot\..\artifacts\Jebtool\Jebtool.exe",[switch]$Window,[switch]$Manager)
$ErrorActionPreference='Stop'
$exePath=(Resolve-Path -LiteralPath $Exe).Path
$info=[Diagnostics.ProcessStartInfo]::new($exePath,'--mcp-server')
$info.UseShellExecute=$false
$info.RedirectStandardInput=$true
$info.RedirectStandardOutput=$true
$info.CreateNoWindow=$true
$proc=[Diagnostics.Process]::Start($info)
try{
    $requests=@(
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"Smoke","version":"1"}}}',
        '{"jsonrpc":"2.0","method":"notifications/initialized"}',
        '{"jsonrpc":"2.0","id":2,"method":"tools/list"}',
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"app_health","arguments":{}}}',
        '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"unknown","arguments":{}}}',
        '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"system_status","arguments":{}}}'
    )
    foreach($line in $requests){$proc.StandardInput.WriteLine($line)}
    $proc.StandardInput.Close()
    $read=$proc.StandardOutput.ReadToEndAsync()
    if(!$proc.WaitForExit(25000)){throw 'MCP timeout'}
    if($proc.ExitCode -ne 0){throw "MCP exit $($proc.ExitCode)"}
    $data=@($read.Result.Trim().Split([char]10)|ForEach-Object {ConvertFrom-Json $_})
    if($data.Count -ne 5 -or $data[0].result.serverInfo.name -ne 'jebtool-remote' -or $data[1].result.tools.Count -ne 3 -or $data[3].error.code -ne -32602){throw 'MCP protocol failed'}
    $metrics=$data[4].result.content[0].text|ConvertFrom-Json
    if($metrics.totalBytes -le 0){throw 'Embedded Rust missing'}
    Write-Host "PASS WPF to Rust, RAM=$($metrics.totalBytes)"
    $result=$data[2].result.content[0].text|ConvertFrom-Json
    if($result.Status -ne 'diagnosed' -or !$result.After.Storage){throw 'Local check failed'}
    Write-Host "PASS MCP stdio, tools, read-only diagnostics, rejected unknown tool. Viewer=$($result.After.Viewer) Home=$($result.After.Home)"
}finally{
    if(!$proc.HasExited){$proc.Kill()}
    $proc.Dispose()
}
if($Window -or $Manager){
    $old=@(Get-Process -Name powershell -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    $terminals=@(Get-Process -Name WindowsTerminal,conhost -ErrorAction SilentlyContinue | Where-Object MainWindowHandle | Select-Object -ExpandProperty Id)
    $app=Start-Process -FilePath $exePath -PassThru
    try{
        for($i=0;$i -lt 80;$i++){
            $app.Refresh()
            if($app.HasExited -or $app.MainWindowTitle -eq 'Jebtool'){throw 'Expected direct manager startup'}
            $gate=Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object {$_.Id -notin $old -and $_.MainWindowTitle -eq 'Jebtool — Xác thực Key bản quyền'} | Select-Object -First 1
            if($gate){break}
            Start-Sleep -Milliseconds 300
        }
        if(!$gate){throw 'Original license window not found'}
        Add-Type -Namespace JebTest -Name Window -MemberDefinition '
            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern IntPtr SendMessage(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp);
        '
        $icon=[JebTest.Window]::SendMessage($gate.MainWindowHandle,128,[IntPtr]1,[IntPtr]::Zero)
        $extra=Get-Process -Name WindowsTerminal,conhost -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Id -notin $terminals }
        if($icon -eq [IntPtr]::Zero -or $extra){throw "Unexpected startup icon=$icon terminal=$extra"}
        Write-Host 'PASS license window with icon and no new terminal window'
        [void]$gate.CloseMainWindow()
        if(!$app.WaitForExit(8000) -or $app.ExitCode -ne 0){throw 'Unexpected exit'}
    }finally{$app.Dispose()}
}
