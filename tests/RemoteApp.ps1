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
if($Window){
    $app=Start-Process -FilePath $exePath -PassThru
    try{
        [void]$app.WaitForInputIdle(20000)
        for($i=0;$i -lt 50;$i++){
            $app.Refresh()
            if($app.MainWindowTitle -eq 'Jebtool' -and $app.Responding){break}
            Start-Sleep -Milliseconds 200
        }
        if($app.MainWindowTitle -ne 'Jebtool' -or !$app.Responding){throw 'Window failed to start'}
        Write-Host 'PASS WPF window responding'
        if($Manager){
            Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
            $root=[System.Windows.Automation.AutomationElement]::FromHandle($app.MainWindowHandle)
            $scope=[System.Windows.Automation.TreeScope]::Descendants
            $condition=[System.Windows.Automation.Condition]::TrueCondition
            $ready=$false
            for($i=0;$i -lt 35;$i++){
                $elements=$root.FindAll($scope,$condition)
                $open=$null
                foreach($element in $elements){
                    $name=$element.Current.Name
                    if($element.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and ($name -eq 'Mở quản trị máy chủ' -or $name -eq 'Open server manager')){$open=$element}
                    if($name -match '\d[.,]\d / \d+[.,]\d GB'){$ready=$true}
                }
                if($ready -and $open){break}
                Start-Sleep -Milliseconds 300
            }
            if(!$ready -or !$open){throw 'Dashboard did not render measured RAM or server button'}
            Write-Host 'PASS real memory value rendered on home page'
            $old=@(Get-Process -Name powershell -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
            $open.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            $gate=$null
            for($i=0;$i -lt 60;$i++){
                $gate=Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object {$_.Id -notin $old -and $_.MainWindowTitle -eq 'Jebtool — Xác thực Key bản quyền'} | Select-Object -First 1
                if($gate){break}
                Start-Sleep -Milliseconds 300
            }
            if(!$gate){throw 'License window not found'}
            Write-Host 'PASS server management opened the license window'
            [void]$gate.CloseMainWindow()
        }
        [void]$app.CloseMainWindow()
        if(!$app.WaitForExit(8000) -or $app.ExitCode -ne 0){throw 'Window did not close cleanly'}
    }finally{
        if(!$app.HasExited){[void]$app.CloseMainWindow()}
        $app.Dispose()
    }
}
