using System.IO;
using System.Reflection;
using System.Runtime.Versioning;
using Windows.AI.MachineLearning;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Windows.Foundation;
using System.Runtime.InteropServices.WindowsRuntime;

namespace RemoteApp;

// Optional Ultralytics YOLOv8 detector. ONNX export: RGB NCHW 1x3x640x640,
// one class (error dialog), no NMS, output 1x5xN, coordinates in input pixels.
internal static class DialogDetector
{
    internal const string Resource="RemoteApp.DialogDetector";
    internal static async Task<Rect?> Find(SoftwareBitmap image)
    {
        if(!OperatingSystem.IsWindowsVersionAtLeast(10,0,19041))return null;
        using var source=typeof(DialogDetector).Assembly.GetManifestResourceStream(Resource);
        if(source==null)return null;
        try{return await Detect(image,source);}
        catch{Store.Log("ai.detector_unavailable");return null;}
    }

    [SupportedOSPlatform("windows10.0.19041")]
    private static async Task<Rect?> Detect(SoftwareBitmap image,Stream source)
    {
        using var weights=new InMemoryRandomAccessStream();
        using(var writer=new DataWriter(weights)){
            using var bytes=new MemoryStream();
            await source.CopyToAsync(bytes);writer.WriteBytes(bytes.ToArray());
            await writer.StoreAsync();writer.DetachStream();
        }
        weights.Seek(0);
        using var model=LearningModel.LoadFromStream(RandomAccessStreamReference.CreateFromStream(weights));
        using var session=new LearningModelSession(model);
        var binding=new LearningModelBinding(session);
        int w=image.PixelWidth,h=image.PixelHeight;
        var bytesBGRA=new byte[checked(w*h*4)];
        image.CopyToBuffer(bytesBGRA.AsBuffer());
        const int n=640,area=n*n;
        double scale=Math.Min(n/(double)w,n/(double)h);
        int width=(int)Math.Round(w*scale),height=(int)Math.Round(h*scale),xPad=(n-width)/2,yPad=(n-height)/2;
        var values=new float[area*3];Array.Fill(values,114f/255f);
        for(int y=0;y<height;y++)
        for(int x=0;x<width;x++){
            int src=4*((int)(y/scale)*w+(int)(x/scale)),dst=(y+yPad)*n+x+xPad;
            values[dst]=bytesBGRA[src+2]/255f;
            values[area+dst]=bytesBGRA[src+1]/255f;
            values[area*2+dst]=bytesBGRA[src]/255f;
        }
        using var input=TensorFloat.CreateFromArray(new long[]{1,3,n,n},values);
        binding.Bind(model.InputFeatures.Single().Name,input);
        var result=await session.EvaluateAsync(binding,"error-dialog");
        using var output=(TensorFloat)result.Outputs[model.OutputFeatures.Single().Name];
        if(output.Shape.Count!=3||output.Shape[0]!=1||output.Shape[1]!=5)return null;
        return Select(output.GetAsVectorView(),checked((int)output.Shape[2]),scale,xPad,yPad,w,h);
    }
    internal static Rect? Select(IReadOnlyList<float> boxes,int count,double scale,int xPad,int yPad,int width,int height)
    {
        var confidence=.60f;Rect? found=null;
        for(int i=0;i<count;i++){
            var score=boxes[4*count+i];
            if(!float.IsFinite(score)||score<=confidence||score>1)continue;
            var cx=boxes[i];var cy=boxes[count+i];var dx=boxes[2*count+i]/2;var dy=boxes[3*count+i]/2;
            var left=Math.Max(0,(cx-dx-xPad)/scale);var right=Math.Min(width,(cx+dx-xPad)/scale);
            var top=Math.Max(0,(cy-dy-yPad)/scale);var bottom=Math.Min(height,(cy+dy-yPad)/scale);
            if(!(right-left>=30&&bottom-top>=15))continue;
            found=new Rect(left,top,right-left,bottom-top);confidence=score;
        }
        return found;
    }
}
