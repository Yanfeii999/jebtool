using System.IO;
using System.Text.RegularExpressions;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using Windows.Globalization;

namespace RemoteApp;

internal static class ScreenshotReader
{
    // Called only for a file chosen by the user. Never capture the active desktop.
    internal static async Task<string> Read(byte[] image)
    {
        using var data=new InMemoryRandomAccessStream();
        using(var writer=new DataWriter(data)){
            writer.WriteBytes(image);
            await writer.StoreAsync();
            writer.DetachStream();
        }
        data.Seek(0);
        var decoder=await BitmapDecoder.CreateAsync(data);
        var engine=OcrEngine.TryCreateFromUserProfileLanguages()??
            OcrEngine.AvailableRecognizerLanguages.Select(OcrEngine.TryCreateFromLanguage).FirstOrDefault(o=>o!=null)
            ??throw new NotSupportedException("Windows OCR");
        double scale=Math.Min(1.0,Math.Min(3000,OcrEngine.MaxImageDimension)/(double)Math.Max(decoder.PixelWidth,decoder.PixelHeight));
        var transform=new BitmapTransform{
            ScaledWidth=(uint)Math.Max(1,decoder.PixelWidth*scale),ScaledHeight=(uint)Math.Max(1,decoder.PixelHeight*scale)
        };
        using var bitmap=await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Premultiplied,
            transform,ExifOrientationMode.RespectExifOrientation,ColorManagementMode.DoNotColorManage);
        var lines=(await engine.RecognizeAsync(bitmap)).Lines.ToList();
        var bounds=await DialogDetector.Find(bitmap);
        if(bounds!=null){
            var inside=lines.Where(l=>l.Words.Any(w=>Overlaps(bounds.Value,w.BoundingRect))).ToList();
            if(inside.Count>0)lines=inside;
        }
        return Clean(string.Join("\n",lines.Select(l=>l.Text)));
    }
    static bool Overlaps(Windows.Foundation.Rect a,Windows.Foundation.Rect b)=>
        a.Left<b.Right&&a.Top<b.Bottom&&a.Right>b.Left&&a.Bottom>b.Top;
    internal static string Clean(string text){
        text=Regex.Replace(text,@"(?im)\b(password|passphrase|api[_ -]?key|token|authorization|secret|mật khẩu)\s*[:=]\s*.*","$1 = [redacted]");
        text=Regex.Replace(text,@"\b(sk-[a-zA-Z0-9_-]{12,}|AIza[\w-]{20,}|gh[pousr]_\w{16,})\b","[redacted]");
        return text.Trim();
    }
}
