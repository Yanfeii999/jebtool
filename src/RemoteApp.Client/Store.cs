using System.IO;
using System.Security.Cryptography;
using System.Text.Json;

namespace RemoteApp;

internal sealed class Preferences
{
    public bool English {get;set;}
    public bool Dark {get;set;}
    public bool FullScreen {get;set;}
    public bool Clipboard {get;set;}
    public string Provider {get;set;}="OpenAI";
    public Dictionary<string,string> Keys {get;set;}=new();
    public Dictionary<string,string> Models {get;set;}=new(){{"OpenAI","gpt-4.1-mini"},{"Gemini","gemini-3.1-flash-lite"},{"Claude","claude-sonnet-4-6"}};
}
internal sealed record Turn(string Role,string Text);
internal sealed class Chat
{
    public string Provider {get;set;}="";
    public List<Turn> Messages {get;set;}=[];
    [System.Text.Json.Serialization.JsonIgnore]
    public string Title=>Messages.FirstOrDefault(m=>m.Role=="user")?.Text.Split('\n')[0]??"";
}
internal static class Store
{
    public static readonly string Root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Jebtool","Remote");
    static readonly object Sync=new();
    static Store(){Directory.CreateDirectory(Root);}
    public static T Get<T>(string name) where T:new()
    {
        string path=Path.Combine(Root,name);
        if(!File.Exists(path))return new T();
        try{
            var data=ProtectedData.Unprotect(File.ReadAllBytes(path),null,DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<T>(data)??new T();
        }catch(Exception e) when(e is CryptographicException or JsonException){
            File.Move(path,path+"."+Guid.NewGuid().ToString("N")+".bak");
            Log("storage.invalid");
            return new T();
        }
    }
    public static void Save<T>(string name,T item)
    {
        lock(Sync){
            string path=Path.Combine(Root,name);
            var tmp=path+"."+Guid.NewGuid().ToString("N");
            try{
                File.WriteAllBytes(tmp, ProtectedData.Protect(JsonSerializer.SerializeToUtf8Bytes(item),null,DataProtectionScope.CurrentUser));
                File.Move(tmp,path,true);
            }finally{if(File.Exists(tmp))File.Delete(tmp);}
        }
    }
    public static string[] Recent(){
        lock(Sync){
            var file=Path.Combine(Root,"events.log");
            return File.Exists(file)?File.ReadLines(file).TakeLast(20).Where(s=>s.Length<100).ToArray():[];
        }
    }
    public static IEnumerable<string> Codes()=>Recent().Select(s=>s.Split(' ').Last())
        .Where(s=>s is "rdp.viewer_opened" or "rdp.viewer_closed" or "rdp.viewer_error" or "desktop.invitation_or_settings" or "storage.invalid" or "ai.failure" or "mcp.diagnosed" or "mcp.verified" or "mcp.no_change" or "mcp.unresolved");
    public static void Log(string code)
    {
        try{WriteLog(code);}catch(IOException){}catch(UnauthorizedAccessException){}
    }
    private static void WriteLog(string code)
    {
        lock(Sync){
            var file=Path.Combine(Root,"events.log");
            if(File.Exists(file)&&new FileInfo(file).Length>65536)File.Move(file,file+".old",true);
            File.AppendAllText(file,$"{DateTime.UtcNow:O} {code}{Environment.NewLine}");
        }
    }
}
