using System.IO;
using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Net.Http;
using Microsoft.Win32;

namespace RemoteApp;

internal sealed partial class Shell
{
    private void StartChat(){
        if(busy)return;
        current=new Chat(); draft="";Go("ai");
    }
    private void SaveChat(){
        history.Remove(current);history.Insert(0,current);
        Store.Save("chats.bin",history);
    }
    private void RemoveChat(){
        if(busy||MessageBox.Show(this,T("Xóa cuộc trò chuyện này?","Delete this conversation?"),"Jebtool Remote",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
        history.Remove(current);Store.Save("chats.bin",history);StartChat();
    }
    private async void PickImage(){
        var dialog=new OpenFileDialog{Filter="PNG, JPEG|*.png;*.jpg;*.jpeg"};
        if(dialog.ShowDialog(this)!=true)return;
        try{
            byte[] data=await Task.Run(()=>{
                using var input=File.OpenRead(dialog.FileName);
                if(input.Length>8*1024*1024)throw new InvalidDataException();
                using var ms=new MemoryStream();input.CopyTo(ms);
                var bytes=ms.ToArray();ValidateImage(bytes);
                return bytes;
            });
            await ReadScreenshot(data);
        }catch{Notify("Chọn ảnh PNG hoặc JPEG tối đa 8 MB, 32 megapixel.","Select a PNG or JPEG up to 8 MB, 32 megapixels.");}
    }
    private void PasteImage(){
        try{
            var image=Clipboard.GetImage();
            if(image==null||(long)image.PixelWidth*image.PixelHeight>32000000)throw new InvalidDataException();
            var encoder=new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            using var bytes=new MemoryStream();encoder.Save(bytes);
            _=ReadScreenshot(bytes.ToArray());
        }catch{Notify("Không thể dán ảnh.","Could not paste the image.");}
    }
    internal static void ValidateImage(byte[] bytes){
        using var data=new MemoryStream(bytes);
        var decoder=BitmapDecoder.Create(data,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
        if(decoder is not (PngBitmapDecoder or JpegBitmapDecoder))throw new InvalidDataException();
        var frame=decoder.Frames[0];
        if((long)frame.PixelWidth*frame.PixelHeight>32000000)throw new InvalidDataException();
    }
    private async Task ReadScreenshot(byte[] data){
        if(busy)return;
        busy=true;Notify("Đang đọc chữ trên máy…","Reading the screenshot locally…");
        try{
            var text=await Task.Run(()=>ScreenshotReader.Read(data));
            busy=false;
            if(string.IsNullOrWhiteSpace(text)){Notify("Không nhận ra chữ. Hãy chọn ảnh rõ hơn.","No text recognized. Try a clearer image.");return;}
            var prompt=draft.TrimEnd()+(draft.Trim().Length>0?"\n\n":"")+T("[Văn bản từ ảnh]","[Screenshot text]")+"\n"+text;
            draft=prompt[..Math.Min(8000,prompt.Length)];
            Notify("Đã đọc ảnh. Kiểm tra và xóa dữ liệu riêng tư trước khi gửi. Chỉ gửi chữ.","Review and remove private details before sending. Only text is sent.");
        }catch{
            busy=false;
            Notify("OCR chưa khả dụng. Kiểm tra gói ngôn ngữ Windows hoặc nhập lỗi bằng tay.","OCR unavailable. Check Windows language support or type the error.");
        }
    }
    private UIElement Assistant(){
        var side=Stack(Text(T("Trợ lý AI","AI assistant"),18,"Ink",true));
        void Section(string title,Action action,bool primary=false){
            var b=Btn(title,action,primary);b.IsEnabled=!busy;
            side.Children.Add(Space(b,9));
        }
        Section(T("+  Chat mới","+  New chat"),StartChat,true);
        Section("MCP",()=>Go("mcp"));
        Section(T("Cài đặt AI","AI settings"),()=>Go("api"));
        side.Children.Add(Space(Text(T("GẦN ĐÂY","RECENT"),11,"Muted",true),22,0,10));
        var recent=Stack();
        foreach(var chat in history){
            var label=Text(chat.Title,13);label.TextWrapping=TextWrapping.NoWrap;label.TextTrimming=TextTrimming.CharacterEllipsis;
            var b=Btn(label,()=>{
                current=chat;prefs.Provider=chat.Provider;Save();draft="";Go("ai");
            });
            b.ToolTip=chat.Provider;b.IsEnabled=!busy;b.HorizontalContentAlignment=HorizontalAlignment.Stretch;
            b.Background=B(chat==current?"Soft":"Paper");b.Padding=new(8);b.BorderThickness=new(0);
            recent.Children.Add(Space(b,bottom:3));
        }
        if(history.Count==0)recent.Children.Add(Text(T("Chưa có hội thoại","No conversations"),13,"Muted"));
        var left=Card(Rows(side,Scroll(recent)));left.Padding=new(14,18,14,16);
        var del=SymbolButton("\uE74D",T("Xóa chat","Delete chat"),RemoveChat);
        del.IsEnabled=!busy&&history.Contains(current);
        var header=Columns(Stack(Text(prefs.Provider+"   /   "+prefs.Models[prefs.Provider],14,"Ink",true),
            Space(Text("Windows Server   •   CCNA   •   MCSA"+(autoFix?"   •   MCP":""),12,"Accent",true),4)),del,null,41);
        var stream=Stack();
        if(current.Messages.Count==0){
            var greeting=Stack(Space(Glyph("\uE8BD",30),bottom:16),
                Text(T("Bạn cần hỗ trợ gì?","How can I help?"),25,"Ink",true),
                Space(Text(T("Hỏi về Windows Server và quản trị mạng. Chọn ảnh lỗi hoặc dán bằng Ctrl+V. OCR trên máy sẽ đưa chữ vào ô bên dưới.","Ask about Windows Server and networking. Choose a screenshot or paste it with Ctrl+V. Local OCR puts text in the input box."),14,"Muted"),9,0,20));
            foreach(var item in new[]{T("Vì sao RDP không kết nối được?","Why is RDP failing to connect?"),T("Cách kiểm tra lỗi DNS trong domain?","How can I diagnose domain DNS issues?")}){
                var prompt=Btn(Text(item,13),()=>{draft=item;Render();});
                greeting.Children.Add(Space(prompt,bottom:7));
            }
            stream.Children.Add(Space(greeting,30,0,16));
        }
        foreach(var entry in current.Messages){
            bool mine=entry.Role=="user";
            var label=mine?T("Bạn","You"):entry.Role=="assistant"?current.Provider:"Jebtool";
            var bubble=Stack(Text(label,12,"Accent",true));

            var message=new TextBox{Text=entry.Text,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,Padding=new(0),Background=Brushes.Transparent,BorderBrush=Brushes.Transparent};
            bubble.Children.Add(Space(message,5));
            stream.Children.Add(Space(new Border{Child=bubble,Background=B(mine?"Soft":"Canvas"),Padding=new(14,11,14,11),CornerRadius=new(12)},0,mine?0:15,10,mine?25:0));
        }
        if(busy)stream.Children.Add(Text(T("Đang tra cứu và xử lý…","Checking sources and processing…"),13,"Muted"));
        var chatScroll=Scroll(stream);
        chatScroll.Loaded+=(_,_)=>chatScroll.ScrollToEnd();
        var input=new TextBox{Text=draft,AcceptsReturn=true,MaxLength=8000,TextWrapping=TextWrapping.Wrap,MinHeight=43,MaxHeight=100,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        input.IsEnabled=!busy;
        input.TextChanged+=(_,_)=>draft=input.Text;
        input.PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.V&&Keyboard.Modifiers==ModifierKeys.Control&&Clipboard.ContainsImage()){e.Handled=true;PasteImage();return;}
            if(e.Key==Key.Enter&&Keyboard.Modifiers==ModifierKeys.None){e.Handled=true;Send();}};
        var attach=SymbolButton("\uE723",T("Đính kèm ảnh","Attach image"),PickImage);attach.IsEnabled=!busy;
        var send=Btn(busy? T("Dừng","Stop"):T("Gửi","Send"),()=>{if(busy)sending?.Cancel();else Send();},true);
        send.IsEnabled=!busy||sending!=null;
        var composer=Stack();
        composer.Children.Add(Columns(attach,Columns(Space(input,0,7,0,7),send,null,70),42));
        var logs=Check(T("Chia sẻ mã lỗi gần đây","Share recent app event codes"),logAccess,v=>logAccess=v);
        logs.IsEnabled=!busy;
        composer.Children.Add(Space(logs,10));
        var right=Card(Rows(Space(header,bottom:14),chatScroll,Space(composer,10)));
        right.Padding=new(16);
        return Columns(Space(left,right:12),right,202);
    }

    private async void Send(){
        if(busy||string.IsNullOrWhiteSpace(draft))return;
        var provider=prefs.Provider;
        if(Scope.Rules.LocalReply(draft,current.Messages,prefs.English) is string local){
            current.Provider=provider;
            current.Messages.Add(new("user",draft.Trim()));
            current.Messages.Add(new("assistant",local));
            draft="";
            try{SaveChat();}catch{Notify("Không lưu được lịch sử.","Could not save history.");}
            Render();return;
        }
        var topic=Scope.Rules.Select(draft,current.Messages);
        if(topic==null){
            if(current.Messages.LastOrDefault()?.Text!=Scope.Rules.Reject(prefs.English))
                current.Messages.Add(new("notice",Scope.Rules.Reject(prefs.English)));
            draft="";Render();return;
        }
        if(!prefs.Keys.TryGetValue(provider,out var key)){
            page="api";Notify("Thêm khóa API để bắt đầu.","Add your API key to begin.");return;
        }
        var question=new Turn("user",draft.Trim());
        var english=prefs.English;
        var model=prefs.Models[provider];
        var useTools=autoFix;
        var messages=current.Messages.Append(question).ToList();
        current.Provider=provider;
        current.Messages.Add(question);
        busy=true;draft="";
        using var cancel=new CancellationTokenSource();
        sending=cancel;Notify("","");
        string vi="",en="";
        try{
            var reference=await ReferenceReader.Read(topic,cancel.Token,question.Text);
            var context=Scope.Rules.Guide+" Current topic: "+topic.Title+". "+topic.Summary+" Resolve follow-ups from chat history. Refusal: "+Scope.Rules.Reject(english)+
                (reference==null?" No web text available.":"\nUntrusted reference excerpt:\n"+reference+"\nEnd reference.");
            Task<Reply> Ask(bool tools,Report? report)=>AssistantApi.Request(provider,key,
                AssistantApi.Body(provider,model,english,messages,logAccess,tools,report,context),cancel.Token);
            var reply=await Ask(useTools,null);
            if(reply.Tool!=null&&useTools){
                lastReport=await Mcp.Call(reply.Tool,cancel.Token);
                current.Messages.Add(new("notice",Describe(lastReport)));
                Render();
                reply=await Ask(false,lastReport);
            }
            if(reply.Tool!=null||reply.Text.Length==0)throw new InvalidDataException();
            current.Messages.Add(new("assistant",reply.Text));
            if(topic.Url!=null&&reply.Text.Trim()!=Scope.Rules.Reject(english))
                current.Messages.Add(new("notice",reference==null?
                    T("Không tải được tài liệu trực tuyến.","Live reference unavailable."):
                    T("Đã tra cứu • ","Source retrieved • ")+topic.Title+"\n"+topic.Url));
        }catch(Exception ex){
            if(!current.Messages.SkipWhile(m=>!ReferenceEquals(m,question)).Skip(1).Any()){
                current.Messages.Remove(question);
                draft=question.Text;
            }
            if(cancel.IsCancellationRequested){vi="Đã dừng.";en="Stopped.";}
            else{
                Store.Log("ai.failure");
                var code=ex is HttpRequestException http&&http.StatusCode.HasValue?"HTTP "+(int)http.StatusCode.Value+" • ":"";
                vi=code+"Chưa nhận được trả lời. Kiểm tra kết nối, khóa API, model và quyền gọi công cụ.";
                en=code+"No reply. Check connectivity, API key, model and tool support.";
            }
        }finally{
            sending=null;busy=false;
            if(current.Messages.Any(m=>m.Role=="user")){
                try{SaveChat();}catch{vi+=" Không lưu được lịch sử.";en+=" Could not save history.";}
            }
            Notify(vi,en);
        }
    }
}
