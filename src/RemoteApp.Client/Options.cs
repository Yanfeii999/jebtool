using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Text.Json;

namespace RemoteApp;

internal sealed partial class Shell
{
    private Report? lastReport;
    private bool checking;
    private UIElement Settings()=>Scroll(Stack(
        Space(Text(T("Cài đặt","Settings"),26,"Ink",true),bottom:22),
        Card(Stack(Text(T("Phiên Remote Desktop","Remote Desktop session"),18,"Ink",true),
            Space(Check(T("Mở toàn màn hình","Open in full screen"),prefs.FullScreen,value=>{prefs.FullScreen=value; Save();}),20),
            Space(Check(T("Chia sẻ clipboard trong phiên RDP","Share the clipboard in RDP"),prefs.Clipboard,value=>{prefs.Clipboard=value; Save();}),18),
            Space(Text(T("Áp dụng từ lần kết nối tiếp theo. Clipboard có thể chứa dữ liệu riêng tư. Chỉ bật với máy tin cậy.","Applies to new connections. Clipboard data can be sensitive. Only enable for trusted computers."),13,"Muted"),12))),
        Space(Card(Stack(Text(T("Trợ lý AI","AI assistant"),18,"Ink",true),
            Space(Text(T("Khóa API và lịch sử được mã hóa theo tài khoản Windows trên máy này.","API keys and history are encrypted for your Windows account on this computer."),13,"Muted"),9,0,18),
            Btn(T("Cài đặt AI","AI settings"),()=>Go("api")))),16)));

    private UIElement Activity(){
        var rows=Stack();
        var entries=Store.Recent();
        if(entries.Length==0)rows.Children.Add(Text(T("Chưa có sự kiện.","No events yet."),14,"Muted"));
        foreach(var entry in entries.Reverse()){
            var parts=entry.Split(' ',2);
            if(parts.Length!=2||!DateTimeOffset.TryParse(parts[0],out var time))continue;
            var label=parts[1] switch{
                "rdp.viewer_opened"=>T("Đã mở trình xem RDP","RDP viewer opened"),
                "rdp.viewer_closed"=>T("Đã đóng trình xem RDP","RDP viewer closed"),
                "rdp.viewer_error"=>T("Lỗi khi chạy trình xem RDP","RDP viewer error"),
                "desktop.invitation_or_settings"=>T("Đã mở tiện ích Windows","Windows utility launched"),
                "storage.invalid"=>T("Dữ liệu lỗi được chuyển sang bản sao lưu","Damaged data moved to backup"),
                "ai.failure"=>T("Lỗi yêu cầu AI","AI request failed"),
                "mcp.diagnosed"=>T("MCP đã kiểm tra","MCP diagnostics complete"),
                "mcp.verified"=>T("MCP đã lưu hồ sơ cũ và xác minh","MCP archived old profiles and verified"),
                "mcp.no_change"=>T("MCP không cần thay đổi","MCP no changes needed"),
                "mcp.unresolved"=>T("MCP chưa xử lý được","MCP issue unresolved"),
                _=>T("Sự kiện khác","Other event")
            };
            rows.Children.Add(Space(Columns(Text(time.ToLocalTime().ToString("dd/MM HH:mm:ss"),13,"Muted"),Text(label),150),7,0,8));
        }
        return Rows(Space(Columns(Text(T("Nhật ký gần đây","Recent activity"),26,"Ink",true),
            Btn(T("Làm mới","Refresh"),Render),null,115),bottom:20),Scroll(Card(rows)));
    }
    private UIElement ApiSettings(){
        var provider=prefs.Provider;
        var group=Row();
        foreach(var name in new[]{"OpenAI","Gemini","Claude"}){
            var select=Btn(name,()=>{prefs.Provider=name;Save();Go("api");},name==provider);
            select.IsEnabled=!busy;
            group.Children.Add(Space(select,right:6));
        }
        var model=new TextBox{Text=prefs.Models[provider],MaxLength=160};
        var key=new PasswordBox{MaxLength=1024,Padding=new(9),Foreground=B("Ink"),Background=B("Canvas"),BorderBrush=B("Edge"),CaretBrush=B("Ink")};
        var has=prefs.Keys.ContainsKey(provider);
        var save=Btn(T("Lưu cài đặt","Save settings"),()=>{
            string id=model.Text.Trim(),secret=key.Password.Trim();
            if(id.Length==0||id.Any(char.IsWhiteSpace)||secret.Any(c=>c<'!'||c>'~')||(!has&&secret=="")){
                Notify("Kiểm tra lại tên model và khóa API.","Check model name and API key.");return;
            }
            prefs.Models[provider]=id;
            if(secret!="")prefs.Keys[provider]=secret;
            Save();
            if(current.Provider!=""&&current.Provider!=provider)StartChat();else Go("ai");
        },true);
        var remove=Btn(T("Xóa khóa","Remove key"),()=>{prefs.Keys.Remove(provider);Save();Notify("Đã xóa khóa.","Key removed.");});
        remove.IsEnabled=has&&!busy;save.IsEnabled=!busy;
        return Scroll(Stack(Space(Columns(Text(T("Cài đặt AI","AI settings"),24,"Ink",true),Btn(T("Trở về","Back"),()=>Go("ai")),null,90),bottom:20),
            Card(Stack(group,Space(Text(AssistantApi.Endpoint(provider).Host,13,"Muted"),10,0,15),
                Space(Text(T("Tên model","Model name"),14,"Ink",true),bottom:6),model,
                Space(Text(has?T("Đã lưu khóa API • bỏ trống để giữ lại","API key saved • leave blank to keep it"):"API key",14,"Ink",true),16,0,6),key,
                Space(Text(T("Khi gửi tin, tối đa 20 tin dạng chữ gần đây được gửi. Ảnh được đọc trên máy, chỉ gửi phần chữ bạn duyệt. Mỗi cuộc trò chuyện dùng một nhà cung cấp.","Sending a message shares up to 20 recent text messages with the selected provider. Screenshots stay on this device. Each conversation uses one provider."),13,"Muted"),16,0,20),
                Row(save,Space(remove,left:8))))));
    }

    private string Describe(Report r){
        var h=r.After;
        string state=r.Status switch{
            "verified"=>T("Đã lưu và kiểm tra lại hồ sơ tạm.","Temporary profiles archived and verified."),
            "no_change"=>T("Không cần sửa hồ sơ tạm.","No profile repair needed."),
            "unresolved"=>T("Chưa khắc phục xong.","Issue unresolved."),
            _=>T("Đã kiểm tra, chưa sửa.","Diagnostics only.")
        };
        string On(bool value)=>value?T("Có","Yes"):T("Không","No");
        return "MCP  •  "+state+"\n"+
            T($"Hồ sơ cũ  {r.Before.StaleProfiles} → {h.StaleProfiles}  •  Đã lưu  {r.Archived}  •  Ghi dữ liệu  {On(h.Storage)}",
              $"Stale profiles  {r.Before.StaleProfiles} → {h.StaleProfiles}  •  Archived  {r.Archived}  •  Writable  {On(h.Storage)}")+"\n"+
            T($"Trình xem  {On(h.Viewer)}  •  Nhận RDP  {On(!h.Home&&h.Enabled)}  •  Cổng đang mở  {On(h.Listening)}",
              $"Viewer  {On(h.Viewer)}  •  RDP enabled  {On(!h.Home&&h.Enabled)}  •  Listener  {On(h.Listening)}");
    }
    private async void CheckMcp(string name){
        if(checking)return;
        checking=true;Notify("Đang chạy MCP…","Running MCP…");
        try{
            lastReport=await Mcp.Call(name);
            checking=false;Notify("Đã nhận kết quả MCP.","MCP result received.");
        }catch{checking=false;lastReport=null;Notify("Không chạy được MCP.","MCP could not run.");}
    }
    private UIElement McpPage(){
        string config="[mcp_servers.jebtool_remote]\ncommand = "+JsonSerializer.Serialize(Environment.ProcessPath)+"\nargs = [\"--mcp-server\"]";
        var test=Btn(T("Kiểm tra","Check"),()=>CheckMcp(Mcp.Inspect),true);
        var repair=Btn(T("Sửa và kiểm tra lại","Repair and verify"),()=>CheckMcp(Mcp.Repair));
        test.IsEnabled=repair.IsEnabled=!checking&&!busy;
        var details=Stack(
            Text(T("Tác vụ cục bộ","Local tools"),18,"Ink",true),
            Space(Text(T("Kiểm tra trình xem, trạng thái RDP và quyền ghi. Khi sửa, ứng dụng chỉ chuyển hồ sơ RDP tạm của Jebtool quá 24 giờ sang .bak và kiểm tra lại.","Check the viewer, RDP status and local storage. Repairs only rename Jebtool temporary RDP profiles older than 24 hours to .bak and check again."),13,"Muted"),8,0,16),
            Row(test,Space(repair,left:8)),
            Space(Check(T("Cho AI gọi MCP trong lần mở ứng dụng này","Allow AI to call MCP while this app is open"),autoFix,v=>autoFix=v),18),
            Space(Text(T("Mỗi tin cho phép một tác vụ. Kết quả kỹ thuật được gửi tới AI, không gồm IP và mật khẩu.","One tool call per message. Technical results are shared with the AI provider, excluding IPs and passwords."),13,"Muted"),7));
        if(lastReport!=null)details.Children.Add(Space(Text(Describe(lastReport),13,"Accent",true),16));
        return Scroll(Stack(Space(Columns(Text("MCP",25,"Ink",true),Btn(T("Trở về","Back"),()=>Go("ai")),null,90),bottom:16),
            Card(details),Space(Card(Stack(Text(T("Cấu hình Codex","Codex configuration"),17,"Ink",true),
                Space(new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap,Text=config,FontFamily=new FontFamily("Consolas")},12,0,12),
                Btn(T("Sao chép cấu hình","Copy configuration"),()=>Copy(config)))),14)));
    }
}
