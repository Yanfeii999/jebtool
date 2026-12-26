using System.Windows;
using System.IO;

namespace RemoteApp;

public partial class App: Application
{
    private Mutex? instance;
    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if(e.Args is ["--read-image",var path])
        {
            ShutdownMode=ShutdownMode.OnExplicitShutdown;
            try{
                using var file=File.OpenRead(path);
                if(file.Length>8388608)throw new InvalidDataException();
                var image=new byte[checked((int)file.Length)];
                await file.ReadExactlyAsync(image);
                var text=await ScreenshotReader.Read(image);
                await using(var output=Console.OpenStandardOutput())
                    await output.WriteAsync(System.Text.Encoding.UTF8.GetBytes(text));
                Shutdown(0);
            }catch{Shutdown(1);}
            return;
        }
        if(e.Args is ["--mcp-server"])
        {
            ShutdownMode=ShutdownMode.OnExplicitShutdown;
            try{Mcp.Serve(Console.OpenStandardInput(), Console.OpenStandardOutput());Shutdown(0);}
            catch{Shutdown(1);}
            return;
        }
        try{
            instance=new Mutex(false,@"Local\Jebtool.ServerManager.Window",out var first);
            if(!first){
                MessageBox.Show("Jebtool đang mở. / Jebtool is already open.","Jebtool");
                Shutdown();return;
            }
            DispatcherUnhandledException+=(_,err)=>{
                if(err.Exception is IOException or UnauthorizedAccessException){
                    err.Handled=true;
                    MessageBox.Show("Không thể đọc hoặc lưu dữ liệu cục bộ. / Local data could not be read or saved.","Jebtool");
                }
            };
            if(Manager.Available){
                ShutdownMode=ShutdownMode.OnExplicitShutdown;
                string signal=@"Local\Jebtool.Tools."+Guid.NewGuid().ToString("N");
                using var request=new EventWaitHandle(false,EventResetMode.AutoReset,signal);
                using var manager=Manager.Start(false,signal);
                Shell? tools=null;
                var poll=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromMilliseconds(250)};
                poll.Tick+=(_,_)=>{
                    if(!request.WaitOne(0))return;
                    if(tools==null){
                        tools=new Shell();
                        tools.Closed+=(_,_)=>tools=null;
                        tools.Show();
                    }
                    tools.WindowState=WindowState.Normal;
                    tools.Activate();
                };
                poll.Start();
                try{await manager.WaitForExitAsync();}
                finally{poll.Stop();}
                Shutdown(manager.ExitCode);
                return;
            }
            MainWindow=new Shell();
            MainWindow.Show();
        }catch(Exception ex){
            MessageBox.Show("Lỗi khởi động / Startup error\n"+ex.GetType().Name+"\n"+ex.Message,"Jebtool");
            Shutdown(1);
        }
    }
    protected override void OnExit(ExitEventArgs e){instance?.Dispose();base.OnExit(e);}
}
