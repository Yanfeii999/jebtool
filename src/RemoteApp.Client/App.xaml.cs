using System.Windows;
using System.IO;

namespace RemoteApp;

public partial class App: Application
{
    private Mutex? instance;
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if(e.Args is ["--mcp-server"])
        {
            ShutdownMode=ShutdownMode.OnExplicitShutdown;
            try{Mcp.Serve(Console.OpenStandardInput(), Console.OpenStandardOutput());Shutdown(0);}
            catch{Shutdown(1);}
            return;
        }
        try{
            instance=new Mutex(false,@"Local\Jebtool.Remote.Window",out var first);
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
            MainWindow=new Shell();
            MainWindow.Show();
        }catch(Exception ex){
            MessageBox.Show("Lỗi khởi động / Startup error\n"+ex.GetType().Name+"\n"+ex.Message,"Jebtool");
            Shutdown(1);
        }
    }
    protected override void OnExit(ExitEventArgs e){instance?.Dispose();base.OnExit(e);}
}
