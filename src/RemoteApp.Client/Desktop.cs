using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using Microsoft.Win32;

namespace RemoteApp;

internal sealed record Destination(string Name, int Port)
{
    public string Address => Name.Contains(':') ? $"[{Name}]:{Port}" : $"{Name}:{Port}";

    public static Destination Parse(string raw)
    {
        var s=raw.Trim();
        if (s.Length is <1 or > 300 || s.Any(c => !(char.IsAsciiLetterOrDigit(c) || ".:-[]".Contains(c))))
            throw new FormatException();
        string host=s;
        string port="3389";
        if (s.StartsWith('['))
        {
            var end=s.IndexOf(']');
            if(end<2 || (s.Length>end+1 && s[end+1]!=':')) throw new FormatException();
            host=s[1..end];
            if(!IPAddress.TryParse(host,out var ipv6)||ipv6.AddressFamily!=AddressFamily.InterNetworkV6)throw new FormatException();
            if(s.Length>end+1)port=s[(end+2)..];
        }
        else if (s.Count(x=>x==':')==1) { var parts=s.Split(':'); host=parts[0]; port=parts[1]; }
        if(!ushort.TryParse(port,out var p)||p==0)throw new FormatException();
        if(IPAddress.TryParse(host,out var ip))
        {
            if (ip.Equals(IPAddress.Any) || ip.Equals(IPAddress.IPv6Any) || ip.Equals(IPAddress.Broadcast) || ip.IsIPv6Multicast ||
                (ip.AddressFamily==AddressFamily.InterNetwork && (ip.ToString()!=host || ip.GetAddressBytes()[0]>=224)))throw new FormatException();
            host=ip.ToString();
        }
        else if(host.Length>253 || Uri.CheckHostName(host)!=UriHostNameType.Dns || host.All(c=>char.IsDigit(c)||c=='.')
            ||host.Split('.').Any(part=>part.Length is 0 or >63 || part[0]=='-' || part[^1]=='-')) throw new FormatException();
        return new(host,p);
    }
}

internal record HostInfo(string[] Addresses,int Port,bool Enabled,bool Listening,bool Home,bool Nla)
{
    public static HostInfo Read()
    {
        const string path=@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server";
        const string tcp=path+@"\WinStations\RDP-Tcp";
        static int ReadValue(string key,string field,int fallback) => Registry.GetValue(key,field,fallback) is int v?v:fallback;
        var port=ReadValue(tcp,"PortNumber",3389);
        var edition=(string?)Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion","EditionID","");
        var home=edition?.StartsWith("Core",StringComparison.OrdinalIgnoreCase)==true;
        var enabled=ReadValue(path,"fDenyTSConnections",1)==0;
        var nla=ReadValue(tcp,"UserAuthentication",0)==1;
        var local=NetworkInterface.GetAllNetworkInterfaces()
            .Where(n=>n.OperationalStatus==OperationalStatus.Up && n.NetworkInterfaceType is not NetworkInterfaceType.Loopback and not NetworkInterfaceType.Tunnel)
            .Select(n=>n.GetIPProperties()).OrderByDescending(p=>p.GatewayAddresses.Any(g=>g.Address.AddressFamily==AddressFamily.InterNetwork&&!g.Address.Equals(IPAddress.Any)))
            .SelectMany(p=>p.UnicastAddresses).Select(u=>u.Address)
            .Where(ip=>ip.AddressFamily==AddressFamily.InterNetwork && !IPAddress.IsLoopback(ip))
            .OrderBy(ip=>ip.ToString().StartsWith("169.254.")).Select(ip=>$"{ip}:{port}").Distinct().ToArray();
        bool listening=IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners().Any(ep=>ep.Port==port && !IPAddress.IsLoopback(ep.Address));
        return new(local,port,enabled,listening,home,nla);
    }
}

internal static class Desktop
{
    public static string SystemTool(string file)=>Path.Combine(Environment.SystemDirectory,file);
    public static bool Has(string file)=>File.Exists(SystemTool(file));
    public static Process Open(string file,params string[] args)
    {
        var start=new ProcessStartInfo(SystemTool(file)){UseShellExecute=false};
        foreach(var arg in args)start.ArgumentList.Add(arg);
        return Process.Start(start) ?? throw new InvalidOperationException();
    }

    // The Windows credential dialog and NLA own authentication. No password enters this process.
    public static string Profile(Destination target, bool clipboard,bool full)
    {
        string[] lines=[
            $"full address:s:{target.Address}", $"screen mode id:i:{(full?2:1)}",
            "prompt for credentials:i:1","enablecredsspsupport:i:1","authentication level:i:2",
            "negotiate security layer:i:1","autoreconnection enabled:i:0","keyboardhook:i:2",
            "smart sizing:i:1","dynamic resolution:i:1","connection type:i:7","networkautodetect:i:1",
            "bandwidthautodetect:i:1","compression:i:1","redirectprinters:i:0","redirectsmartcards:i:0",
            "redirectcomports:i:0","drivestoredirect:s:","devicestoredirect:s:","audiocapturemode:i:0",
            $"redirectclipboard:i:{(clipboard?1:0)}"
        ];
        return string.Join("\r\n",lines)+"\r\n";
    }

    public static async Task Run(Destination target,bool clipboard,bool full,Action opened)
    {
        string path=Path.Combine(Store.Root,$"{Guid.NewGuid():N}.rdp");
        try
        {
            await File.WriteAllTextAsync(path,Profile(target,clipboard,full),Encoding.Unicode);
            using var viewer=Open("mstsc.exe",path,"/prompt");
            opened();
            await viewer.WaitForExitAsync();
            if(viewer.ExitCode!=0)throw new IOException();
        }
        finally {File.Delete(path);}
    }
}
