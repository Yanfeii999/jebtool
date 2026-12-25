using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace RemoteApp;

internal sealed record Health(bool Storage,bool Viewer,bool Assistance,bool Home,bool Enabled,bool Listening,bool Nla,int StaleProfiles)
{
    internal static IEnumerable<string> Stale(string root) =>
        Directory.EnumerateFiles(root,"*.rdp",SearchOption.TopDirectoryOnly)
        .Where(p=>Regex.IsMatch(Path.GetFileName(p),@"\A[a-f0-9]{32}\.rdp\z") &&
        !File.GetAttributes(p).HasFlag(FileAttributes.ReparsePoint) &&
        File.GetLastWriteTimeUtc(p)<DateTime.UtcNow.AddDays(-1));

    internal static Health Read(string root)
    {
        var host=HostInfo.Read();
        bool writable;
        var probe=Path.Combine(root,Guid.NewGuid().ToString("N")+".tmp");
        try{
            using var f=new FileStream(probe,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None,1,FileOptions.DeleteOnClose);
            f.WriteByte(37); f.Position=0;
            writable=f.ReadByte()==37;
        }catch{writable=false;}
        return new(writable,Desktop.Has("mstsc.exe"),Desktop.Has("msra.exe"),host.Home,host.Enabled,host.Listening,host.Nla,Stale(root).Count());
    }
}
internal sealed record Report(Health Before, Health After,int Archived,string Status)
{
    internal static Report Run(string root,bool repair)
    {
        var before=Health.Read(root);
        if(!repair)return new(before,before,0,"diagnosed");
        int moved=0;
        foreach(var path in Health.Stale(root).ToArray())
        {
            // Preserve interrupted viewer profiles without touching the Windows RDP configuration.
            try{File.Move(path,path+".bak");moved++;}
            catch(IOException){}catch(UnauthorizedAccessException){}
        }
        var after=Health.Read(root);
        string status=after.StaleProfiles!=0||!after.Storage ? "unresolved" : moved==0?"no_change":"verified";
        return new(before,after,moved,status);
    }
}

internal static class Mcp
{
    public const string Inspect="app_health", Repair="repair_workspace";
    public static readonly Dictionary<string,string> Descriptions=new(){
        [Inspect]="Check local Windows RDP capabilities, application storage and stale temporary profile count. No personal data.",
        [Repair]="Archive only Jebtool temporary connection profiles older than 24 hours and verify the resulting count. Does not change Windows or fix connectivity."
    };
    public static object Schema=>new{type="object",properties=new{},additionalProperties=false};
    internal static object? Dispatch(JsonElement req)
    {
        if(req.ValueKind!=JsonValueKind.Object)return Failure(null,-32600,"Invalid request");
        bool hasId=req.TryGetProperty("id",out var id);
        if(!req.TryGetProperty("method",out var m)||m.ValueKind!=JsonValueKind.String ||
           !req.TryGetProperty("jsonrpc",out var rpc)||rpc.ToString()!="2.0")
            return Failure(null,-32600,"Invalid request");
        if(!hasId)return null;
        id=id.Clone(); // The reply outlives the request JsonDocument.
        object Ok(object result)=>new{jsonrpc="2.0",id,result};
        req.TryGetProperty("params",out var p);
        var endpoints=new Dictionary<string,string>(Descriptions);
        if(Manager.Available)endpoints["system_status"]="Read CPU usage, RAM and uptime via Jebtool Rust.";
        switch(m.GetString()){
            case "initialize":
                var version=p.ValueKind==JsonValueKind.Object && p.TryGetProperty("protocolVersion",out var pv)?pv.ToString():"";
                return Ok(new{protocolVersion=version is "2024-11-05" or "2025-03-26" or "2025-06-18" or "2025-11-25"?version:"2025-06-18",
                    capabilities=new{tools=new{}},serverInfo=new{name="jebtool-remote",version="1.0.0"}});
            case "ping":return Ok(new{});
            case "tools/list":return Ok(new{tools=endpoints.Select(k=>new{name=k.Key,description=k.Value,inputSchema=Schema})});
            case "tools/call":
                if(p.ValueKind!=JsonValueKind.Object||!p.TryGetProperty("name",out var n)||!endpoints.ContainsKey(n.ToString())
                    ||(p.TryGetProperty("arguments",out var a)&&(a.ValueKind!=JsonValueKind.Object||a.EnumerateObject().Any())))
                    return Failure(id,-32602,"Unknown tool or unexpected arguments");
                try{
                    if(n.ToString()=="system_status"){
                        var snapshot=Task.Run(Manager.Read).GetAwaiter().GetResult();
                        return Ok(new{content=new[]{new{type="text",text=JsonSerializer.Serialize(snapshot, new JsonSerializerOptions{PropertyNamingPolicy=JsonNamingPolicy.CamelCase})}},isError=false});
                    }
                    var result=Report.Run(Store.Root,n.ToString()==Repair);
                    Store.Log("mcp."+result.Status);
                    return Ok(new{content=new[]{new{type="text",text=JsonSerializer.Serialize(result)}},isError=result.Status=="unresolved"});
                }catch{return Ok(new{content=new[]{new{type="text",text="Local health check failed."}},isError=true});}
            default:return Failure(id,-32601,"Method not found");
        }
    }
    static object Failure(object? id,int code,string message)=>new{jsonrpc="2.0",id,error=new{code,message}};
    public static void Serve(Stream input,Stream output)
    {
        using var reader=new StreamReader(input,Encoding.UTF8);
        using var writer=new StreamWriter(output,new UTF8Encoding(false)){AutoFlush=true,NewLine="\n"};
        while(reader.ReadLine() is string line){
            object? response;
            try{
                using var doc=JsonDocument.Parse(line);
                response=Dispatch(doc.RootElement);
            }catch(JsonException){response=Failure(null,-32700,"Parse error");}
            if(response!=null)writer.WriteLine(JsonSerializer.Serialize(response));
        }
    }

    public static async Task<Report> Call(string tool,CancellationToken cancel=default)
    {
        if(!Descriptions.ContainsKey(tool))throw new ArgumentException();
        var info=new ProcessStartInfo(Environment.ProcessPath!){
            UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,CreateNoWindow=true,
            StandardInputEncoding=new UTF8Encoding(false),StandardOutputEncoding=Encoding.UTF8
        };
        info.ArgumentList.Add("--mcp-server");
        using var child=Process.Start(info)??throw new IOException();
        using var timer=CancellationTokenSource.CreateLinkedTokenSource(cancel);
        timer.CancelAfter(TimeSpan.FromSeconds(20));
        try{
            async Task<JsonNode> Rpc(int id,string method,object parameters){
                await child.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new{jsonrpc="2.0",id,method,@params=parameters}));
                var response=JsonNode.Parse(await child.StandardOutput.ReadLineAsync(timer.Token)??throw new IOException());
                if(response?["id"]?.GetValue<int>()!=id)throw new InvalidDataException();
                return response["result"]??throw new InvalidDataException();
            }
            await Rpc(1,"initialize",new{protocolVersion="2025-06-18",capabilities=new{},clientInfo=new{name="Jebtool",version="1.0"}});
            await child.StandardInput.WriteLineAsync("""{"jsonrpc":"2.0","method":"notifications/initialized"}""");
            var list=await Rpc(2,"tools/list",new{});
            if(list["tools"]?.AsArray().Any(t=>t?["name"]?.ToString()==tool)!=true)throw new InvalidDataException();
            var call=await Rpc(3,"tools/call",new{name=tool,arguments=new{}});
            child.StandardInput.Close();
            await child.WaitForExitAsync(timer.Token);
            return JsonSerializer.Deserialize<Report>(call["content"]![0]!["text"]!.ToString())??throw new IOException();
        }
        finally{if(!child.HasExited)child.Kill();}
    }
}
