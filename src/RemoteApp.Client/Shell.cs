using System.Diagnostics;
using System.IO;
using System.Net.NetworkInformation;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Microsoft.Win32;


using Align = System.Windows.HorizontalAlignment;
using BrushColor = System.Windows.Media.Color;


namespace RemoteApp;

internal sealed partial class Shell : Window
{
    private readonly Preferences prefs=Store.Get<Preferences>("prefs.bin");
    private readonly List<Chat> history=Store.Get<List<Chat>>("chats.bin");
    private readonly Grid content=new();
    private string page=Manager.Available?"ai":"desk",address="",draft="",noteVi="",noteEn="";
    private bool viewerOpen,busy,logAccess,autoFix;
    private Chat current=new();
    private CancellationTokenSource? sending;
    private string T(string vi,string en)=>prefs.English?en:vi;
    private Brush B(string name)=>(Brush)FindResource(name);
    private static SolidColorBrush Hex(string hex)=>new((BrushColor)ColorConverter.ConvertFromString(hex));
    private static readonly FontFamily Symbols=new("Segoe MDL2 Assets");
    public Shell()
    {
        Title="Jebtool";
        Loaded+=(_,_)=>MeasureLocal();
        FontFamily=new("Segoe UI"); FontSize=14;
        Width=Math.Min(1120,SystemParameters.WorkArea.Width);
        Height=Math.Min(755,SystemParameters.WorkArea.Height);
        MinWidth=Math.Min(870,Width); MinHeight=Math.Min(576,Height);
        WindowStartupLocation=WindowStartupLocation.CenterScreen;
        UseLayoutRounding=true;
        TextOptions.SetTextFormattingMode(this,TextFormattingMode.Display);
        Content=content;
        Render();
        NetworkChange.NetworkAddressChanged+=AddressChanged;
        Closed+=(_,_)=>{NetworkChange.NetworkAddressChanged-=AddressChanged;sending?.Cancel();};
    }
    private void AddressChanged(object? o,EventArgs a)=>Dispatcher.BeginInvoke(()=>{if(page=="desk")Render();});
    private void Save()=>Store.Save("prefs.bin",prefs);
    private void Notify(string vi,string en){noteVi=vi;noteEn=en;Render();}
    private void Go(string newPage){page=newPage;Notify("","");}
    private void Theme(){
        foreach(var (k,v) in new Dictionary<string,string>{
            ["Canvas"]="#0E1726",["Paper"]="#172338",["Ink"]="#F1F6FF",["Muted"]="#ACBED7",["Edge"]="#30445F",["Soft"]="#18385A",["Accent"]="#77BDFF"
        }) {
            if(prefs.Dark)Resources[k]=Hex(v);else Resources.Remove(k);
        }
        Foreground=B("Ink");Background=B("Canvas");content.Background=Background;
    }
    private TextBlock Text(string value,double size=14,string tone="Ink",bool bold=false)=>new(){
        Text=value,FontSize=size,Foreground=B(tone),FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,TextWrapping=TextWrapping.Wrap
    };
    private TextBlock Glyph(string glyph,double size=17,string tone="Accent") {
        var t=Text(glyph,size,tone);t.FontFamily=Symbols;return t;
    }
    private static TElement Space<TElement>(TElement c,double top=0,double right=0,double bottom=0,double left=0) where TElement:FrameworkElement {
        c.Margin=new Thickness(left,top,right,bottom);return c;
    }
    private Button Btn(object caption,Action act,bool primary=false){
        var b=new Button{Content=caption};
        if(primary)b.Style=(Style)FindResource("Action");
        b.Click+=(_,_)=>act();return b;
    }
    private Button SymbolButton(string glyph,string hint,Action act){
        var b=Btn(Glyph(glyph,16,"Ink"),act); b.ToolTip=hint; b.Padding=new(11);
        System.Windows.Automation.AutomationProperties.SetName(b,hint);
        return b;
    }
    private static StackPanel Stack(params UIElement[] children){
        var p=new StackPanel();foreach(var c in children)p.Children.Add(c);return p;
    }
    private static StackPanel Row(params UIElement[] children){
        var p=Stack(children);p.Orientation=Orientation.Horizontal;return p;
    }
    private static Grid Columns(UIElement left,UIElement right,double? leftWidth=null,double? rightWidth=null){
        var grid=new Grid();
        grid.ColumnDefinitions.Add(new(){Width=leftWidth is double a?new(a):new(1,GridUnitType.Star)});
        grid.ColumnDefinitions.Add(new(){Width=rightWidth is double b?new(b):new(1,GridUnitType.Star)});
        grid.Children.Add(left);grid.Children.Add(right);Grid.SetColumn(right,1);
        return grid;
    }
    private Border Card(UIElement body)=>new(){Style=(Style)FindResource("Card"),Child=body};
    private static DockPanel Rows(UIElement top,UIElement center,UIElement? foot=null){
        var grid=new DockPanel();DockPanel.SetDock(top,Dock.Top);grid.Children.Add(top);
        if(foot!=null){DockPanel.SetDock(foot,Dock.Bottom);grid.Children.Add(foot);}
        grid.Children.Add(center);return grid;
    }
    private static ScrollViewer Scroll(UIElement child)=>new(){Content=child,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
    private CheckBox Check(string title,bool value,Action<bool> update){
        var box=new CheckBox{IsChecked=value,Content=Space(Text(title,13),left:5),Foreground=B("Ink")};
        box.Click+=(_,_)=>update(box.IsChecked==true);
        return box;
    }
    private void Render(){
        Theme();
        content.Children.Clear();
        using var logo=typeof(Shell).Assembly.GetManifestResourceStream("Jebtool.Logo")!;
        var icon=new IconBitmapDecoder(logo,BitmapCreateOptions.PreservePixelFormat,BitmapCacheOption.OnLoad).Frames.MaxBy(f=>f.PixelWidth)!;
        Icon=icon;
        var mark=new Image{Source=icon,Width=44,Height=44};
        var brand=Row(mark,Space(Stack(Text("Jebtool",17,"Ink",true),Text(T("Quản trị máy chủ","Server management"),12,"Muted")),left:12));
        Button Language(string label,bool chosen){
            var b=Btn(label,()=>{prefs.English=label=="EN";Save(); Render();},chosen);b.Padding=new(13,6,13,6);return b;
        }
        var tools=Row(Language("VI",!prefs.English),Space(Language("EN",prefs.English),left:3),
            Space(SymbolButton(prefs.Dark?"\uE706":"\uE708",T("Sáng / tối","Light / dark"),()=>{prefs.Dark=!prefs.Dark;Save();Render();}),left:16),
            Space(SymbolButton("\uE713",T("Cài đặt","Settings"),()=>Go("settings")),left:8));
        tools.VerticalAlignment=VerticalAlignment.Center;tools.HorizontalAlignment=Align.Right;
        var head=new Border{Background=B("Paper"),BorderBrush=B("Edge"),BorderThickness=new(0,0,0,1),Padding=new(23,15,23,15),Child=Columns(brand,tools,null,250)};
        var nav=Stack(Space(Text(T("KHÔNG GIAN","WORKSPACE"),11,"Muted",true),12,0,14,12));
        void Tab(string key,string glyph,string title){
            bool active=page==key || (key=="ai" && page is "mcp" or "api");
            var b=Btn(Row(Glyph(glyph,17,active?"Accent":"Muted"),Space(Text(title,14,active?"Accent":"Ink",true),left:11)),()=>Go(key));
            b.HorizontalContentAlignment=Align.Left; b.Background=B(active?"Soft":"Paper"); b.BorderThickness=new(0); b.Padding=new(12,13,12,13);
            nav.Children.Add(Space(b,bottom:5));
        }
        if(Manager.Available)Tab("server","\uE80F",T("Trang chủ","Home"));
        Tab("desk","\uE7F8",T("Kết nối","Connect"));
        Tab("ai","\uE8BD",T("Trợ lý AI","AI assistant"));
        Tab("log","\uE81C",T("Nhật ký","Activity"));
        var info=Stack(Text(Environment.MachineName,13,"Ink",true),Space(Text("Windows • "+Environment.OSVersion.Version.Build,12,"Muted"),5),Space(Text("Jebtool 1.1.11",12,"Muted"),5));
        var side=new Border{Background=B("Paper"),BorderBrush=B("Edge"),BorderThickness=new(0,0,1,0),Padding=new(14,18,14,23),Child=Rows(nav,new Border(),Space(info,left:12))};
        UIElement body=page switch {"server"=>ServerPage(),"desk"=>Home(),"ai"=>Assistant(),"api"=>ApiSettings(),"mcp"=>McpPage(),"log"=>Activity(),_=>Settings()};
        var status=Text(T(noteVi,noteEn),13,"Accent",true);
        var area=Rows(new Border(),body,string.IsNullOrEmpty(status.Text)?null:Space(status,12));
        Space(area,24,26,20,26);
        content.Children.Add(Rows(head,Columns(side,area,186)));
    }

    private UIElement Home(){
        HostInfo status;
        try{status=HostInfo.Read();}catch{
            status=new([],3389,false,false,false,false);
            noteVi="Không đọc được trạng thái mạng. Bạn vẫn có thể nhập địa chỉ.";
            noteEn="Local network status is unavailable. You can still enter a destination.";
        }
        var online=status.Addresses.Length>0;
        var label=online?T("LAN khả dụng","LAN available"):T("Chưa có IP LAN","No LAN address");
        var dot=new Ellipse {Fill=Hex(online?"#16A178":"#E4A33D"),Width=9,Height=9};
        var badge=Row(dot,Space(Text(label,13,"Muted",true),left:8),Space(SymbolButton("\uE72C",T("Làm mới","Refresh"),Render),left:12));
        badge.HorizontalAlignment=Align.Right;
        var intro=Columns(Text(T("Kết nối máy tính","Desktop connection"),28,"Ink",true),badge,null,206);
        var endpoint=new TextBox {Text=address,FontSize=17,MaxLength=300,MinHeight=46};
        endpoint.TextChanged+=(_,_)=>address=endpoint.Text;
        endpoint.KeyDown+=(_,e)=>{if(e.Key==Key.Enter){e.Handled=true;Connect();}};
        var connect=Btn(viewerOpen?T("Đang mở trình xem","Viewer open"):T("Kết nối  →","Connect  →"),Connect,true);
        connect.IsEnabled=!viewerOpen;
        connect.MinHeight=44;
        var view=Card(Stack(
            Space(Glyph("\uE8AF",26),bottom:15),Text(T("Điều khiển máy khác","Control another PC"),19,"Ink",true),
            Space(Text(T("Nhập địa chỉ của máy nhận kết nối trên mạng nội bộ.","Enter the address of the receiving computer on your LAN."),13,"Muted"),8,0,22),
            Space(Text(T("IP hoặc tên máy và cổng","IP or hostname and port"),13,"Ink",true),bottom:8),endpoint,
            Space(Text(T("Ví dụ  192.168.1.25:3389","Example  192.168.1.25:3389"),12,"Muted"),7,0,18),
            connect,Space(Text(T("Nhập tài khoản và mật khẩu của máy đích trong cửa sổ Windows.","Enter credentials for the remote PC in the Windows dialog."),12,"Muted"),12)
        ));
        var receive=Stack(Space(Glyph("\uE839",25),bottom:15),Text(T("Máy của bạn","This computer"),19,"Ink",true),
            Space(Text(Environment.MachineName,14,"Muted"),8,0,16));
        if(!online)receive.Children.Add(Text(T("Kiểm tra cáp mạng hoặc Wi-Fi.","Check the network cable or Wi-Fi.")));
        var addresses=Stack();
        foreach(var ip in status.Addresses){
            var copy=SymbolButton("\uE8C8",T("Sao chép địa chỉ","Copy address"),()=>Copy(ip));
            addresses.Children.Add(Space(Columns(Text(ip,16,"Accent",true),copy,null,42),bottom:4));
        }
        var addressList=Scroll(addresses);addressList.MaxHeight=132;
        receive.Children.Add(addressList);
        string state=status.Home?T("Windows Home chỉ kết nối đi. Để cùng xem màn hình, dùng lời mời bên dưới.","Windows Home is viewer-only. Use an invitation below to share this screen."):
            !status.Enabled?T("Remote Desktop đang tắt.","Remote Desktop is off."):
            !status.Listening?T("Chưa có dịch vụ lắng nghe trên cổng RDP.","No listener on the RDP port."):
            status.Nla?T("Cổng RDP đang mở trên máy • NLA bật","Local RDP listener • NLA enabled"):T("Cổng RDP đang mở • Kiểm tra NLA","Local RDP listener • Check NLA");
        receive.Children.Add(Space(Text(state,13,"Muted"),10,0,18));
        if(!status.Home && Desktop.Has("SystemPropertiesRemote.exe"))
            receive.Children.Add(Btn(T("Cài đặt Remote Desktop","Remote Desktop settings"),()=>Launch("SystemPropertiesRemote.exe")));
        var assist=Btn(T("Mở lời mời","Open invitations"),()=>Launch("msra.exe"));
        var supported=Desktop.Has("msra.exe");
        assist.IsEnabled=supported;
        var help=Card(Columns(Space(Stack(
            Text(T("Cùng xem một màn hình","Share the same desktop"),17,"Ink",true),
            Space(Text(!supported?T("Windows Remote Assistance chưa có trên máy này.","Windows Remote Assistance is unavailable here."):
                T("Tạo hoặc mở tệp mời Windows Remote Assistance. Trao mật khẩu riêng và duyệt yêu cầu điều khiển trên máy nhận hỗ trợ.","Create or open a Windows Remote Assistance invitation. Share its password separately and approve control on the host."),13,"Muted"),6)),right:16),assist,null,150));
        assist.VerticalAlignment=VerticalAlignment.Center;
        return Scroll(Stack(intro,Space(Text(T("Mạng nội bộ   /   Windows Remote Desktop","Local network   /   Windows Remote Desktop"),14,"Muted"),6,0,24),
            Columns(Space(view,right:8),Space(Card(receive),left:8)),Space(help,16),
            Space(Text(T("Trong phiên RDP, dùng Ctrl + Alt + End để mở màn hình bảo mật Windows. Ctrl + Shift + Esc mở Task Manager khi phiên nhận phím tắt.","In RDP use Ctrl + Alt + End for Windows Security. Ctrl + Shift + Esc opens Task Manager when shortcuts go to the remote PC."),12,"Muted"),15)));
    }

    private void Copy(string value){
        try{Clipboard.SetText(value);Notify("Đã sao chép.","Copied.");}
        catch{Notify("Clipboard đang bận.","Clipboard busy.");}
    }
    private void Launch(string name){
        try{using var p=Desktop.Open(name);Store.Log("desktop.invitation_or_settings");}
        catch{Notify("Không mở được tiện ích Windows.","Windows utility unavailable.");}
    }
    private async void Connect(){
        if(viewerOpen)return;
        try{
            var d=Destination.Parse(address);
            if(!Desktop.Has("mstsc.exe")){Notify("Máy chưa có trình xem RDP.","Windows RDP viewer unavailable.");return;}
            viewerOpen=true;
            await Desktop.Run(d,prefs.Clipboard,prefs.FullScreen,()=>{
                Store.Log("rdp.viewer_opened");
                Notify("Đã mở Remote Desktop. Xác minh đúng máy trước khi đăng nhập.","Remote Desktop opened. Verify the destination before signing in.");
            });
            Store.Log("rdp.viewer_closed");viewerOpen=false;
            Notify("Trình xem đã đóng.","Viewer closed.");
        } catch(FormatException){viewerOpen=false;Notify("Kiểm tra IP, tên máy và cổng từ 1 đến 65535.","Check the address and port (1–65535).");}
        catch{viewerOpen=false;Store.Log("rdp.viewer_error");Notify("Không mở được Remote Desktop. Kiểm tra Nhật ký.","Unable to start Remote Desktop. See Activity.");}
    }

}
