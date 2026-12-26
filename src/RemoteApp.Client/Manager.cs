using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;

namespace RemoteApp;

internal sealed record Machine(double CpuPercent,ulong AvailableBytes,ulong TotalBytes,ulong UptimeSeconds);
internal static class Manager
{
    private const string Name="RemoteApp.Manager.exe";
    public static bool Available=>typeof(Manager).Assembly.GetManifestResourceNames().Contains(Name);
    private static readonly object Sync=new();

    // The same audited Rust build handles both the original UI and hardware queries.
    internal static Process Start(bool metrics,string? signal=null)
    {
        lock(Sync){
            using var stream=typeof(Manager).Assembly.GetManifestResourceStream(Name)??throw new FileNotFoundException();
            var data=new byte[checked((int)stream.Length)];
            stream.ReadExactly(data);
            var dir=Path.Combine(Store.Root,"Manager");
            Directory.CreateDirectory(dir);
            var version=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(data))[..16];
            var file=Path.Combine(dir,$"Jebtool.Server-{version}.exe");
            if(!File.Exists(file)){
                var temp=file+"."+Guid.NewGuid().ToString("N")+".tmp";
                try{
                    using(var output=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None))output.Write(data);
                    try{File.Move(temp,file);}catch(IOException)when(File.Exists(file)){}
                }finally{if(File.Exists(temp))File.Delete(temp);}
            }
            using var check=new FileStream(file,FileMode.Open,FileAccess.Read,FileShare.Read);
            if(check.Length!=data.Length)throw new InvalidDataException();
            var copy=new byte[data.Length];check.ReadExactly(copy);
            if(!copy.AsSpan().SequenceEqual(data))throw new InvalidDataException();
            var info=new ProcessStartInfo(file){
                UseShellExecute=false,WorkingDirectory=dir,RedirectStandardInput=metrics,RedirectStandardOutput=metrics
            };
            if(signal!=null){
                info.Environment["JEBTOOL_TOOLS_SIGNAL"]=signal;
                info.Environment["JEBTOOL_PUBLIC_EXE"]=Environment.ProcessPath!;
            }
            if(metrics)info.ArgumentList.Add("--mcp-server");
            return Process.Start(info)??throw new IOException();
        }
    }
    public static async Task<Machine> Read()
    {
        using var child=Start(true);
        try{
            using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(12));
            var input=child.StandardInput;
            await input.WriteLineAsync("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"Jebtool","version":"1.1.1"}}}""");
            await input.WriteLineAsync("""{"jsonrpc":"2.0","method":"notifications/initialized"}""");
            await input.WriteLineAsync("""{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"system_status","arguments":{}}}""");
            input.Close();
            await child.StandardOutput.ReadLineAsync(timeout.Token);
            var line=await child.StandardOutput.ReadLineAsync(timeout.Token)??throw new IOException();
            var json=JsonNode.Parse(line)!["result"]!["content"]![0]!["text"]!.ToString();
            await child.WaitForExitAsync(timeout.Token);
            return JsonSerializer.Deserialize<Machine>(json,new JsonSerializerOptions{PropertyNameCaseInsensitive=true})??throw new InvalidDataException();
        }finally{if(!child.HasExited)child.Kill();}
    }
}

internal sealed partial class Shell
{
    private Machine? machine;
    private bool measuring,managerRunning;
    private async void MeasureLocal(){
        if(measuring||!Manager.Available)return;
        measuring=true;
        try{
            machine=await Task.Run(Manager.Read);
            if(page=="server")Notify("","");
        }catch{
            machine=null;
            if(page=="server")Notify("Chưa nhận được số liệu từ Rust.","No hardware data from Rust.");
        }finally{measuring=false;}
    }
    private async void OpenManager(){
        if(managerRunning)return;
        try{
            using var server=Manager.Start(false);
            managerRunning=true;Notify("Đã mở cửa sổ quản trị.","Opened the management window.");
            await server.WaitForExitAsync();
            managerRunning=false;
            if(server.ExitCode!=0)Notify("Không mở được phần quản trị. Xem thông báo Windows.","Manager failed to start. Check the Windows message.");
            else Notify("","");
        }catch{managerRunning=false;Notify("Không khởi động được phần quản trị.","Could not start the server manager.");}
    }
    private UIElement ServerPage(){
        var title=Columns(Text(T("Tổng quan hệ thống","System overview"),27,"Ink",true),
            Btn(T("Làm mới","Refresh"),MeasureLocal),null,110);
        var cpu=machine==null?"—":$"{machine.CpuPercent:F1}%";
        var ram=machine==null?"—":$"{(machine.TotalBytes-machine.AvailableBytes)/1073741824.0:F1} / {machine.TotalBytes/1073741824.0:F1} GB";
        var uptime=machine==null?"":TimeSpan.FromSeconds(machine.UptimeSeconds).ToString(@"d\.hh\:mm");
        Border Metric(string title,string metric,string glyph)=>Card(Stack(Glyph(glyph,22),
            Space(Text(title,13,"Muted",true),12,0,4),Text(metric,23,"Ink",true)));
        var open=Btn(managerRunning?T("Cửa sổ đang mở","Already open"):T("Mở quản trị máy chủ","Open server manager"),OpenManager,true);
        open.Visibility=Visibility.Collapsed;
        open.VerticalAlignment=VerticalAlignment.Center;
        var admin=Card(Columns(Space(Stack(Text("Windows Server",20,"Ink",true),
            Space(Text(T("Quản lý Active Directory, DNS, DHCP, GPO, IIS, giám sát và sao lưu.","Manage Active Directory, DNS, DHCP, GPO, IIS, monitoring and backups."),14,"Muted"),8)),right:18),open,null,0));
        Border Shortcut(string title,string details,string label,string key)=>Card(Stack(Text(title,17,"Ink",true),
            Space(Text(details,13,"Muted"),8,0,15),Btn(label,()=>Go(key))));
        return Scroll(Stack(title,Space(Text(Environment.MachineName+"    •    "+
            (machine==null?T("Chưa có số liệu","Awaiting measurements"):T("Thời gian hoạt động ","Uptime ")+uptime),13,"Muted"),8,0,22),
            Columns(Space(Metric("CPU",cpu,"\uE950"),right:8),Space(Metric("RAM",ram,"\uE7F8"),left:8)),
            Space(admin,16,0,16),
            Columns(Space(Shortcut(T("Trợ lý AI","AI assistant"),T("Đọc ảnh lỗi trên máy và tra cứu tài liệu Windows Server, CCNA, MCSA.","Read screenshot text locally and check server and network documentation."),T("Mở trò chuyện","Open chat"),"ai"),right:8),
                    Space(Shortcut("Remote Desktop",T("Kết nối bằng địa chỉ IP hoặc mở lời mời hỗ trợ trên Windows.","Connect by IP or open a Windows assistance invitation."),T("Mở kết nối","Connect"),"desk"),left:8))));
    }
}
