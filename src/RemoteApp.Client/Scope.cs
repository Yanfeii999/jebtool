using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace RemoteApp;

internal record Topic(string Title,string Match,string? Url,string? Summary=null);
internal record QuickReplies(string Hello,string Count,string Number,string HiVi,string HiEn,string GpoVi,string GpoEn);
internal record Scope(QuickReplies Quick,string Definition,string Deny,string Follow,string Refusal,string EnglishRefusal,string Guide,Topic[] Topics)
{
    public static readonly Scope Rules=Load();
    private static Scope Load(){
        using var file=typeof(Scope).Assembly.GetManifestResourceStream("RemoteApp.topics.json")!;
        return JsonSerializer.Deserialize<Scope>(file,new JsonSerializerOptions{PropertyNameCaseInsensitive=true})!;
    }
    static string Normalize(string text){
        var plain=text.ToLowerInvariant().Replace('đ','d').Normalize(NormalizationForm.FormD);
        return Regex.Replace(Regex.Replace(plain,@"[\p{Mn}\p{Cf}]",""),@"\s+"," ").Trim();
    }
    static bool Matches(string s,string pattern)=>Regex.IsMatch(s,@"\b(?:"+pattern+@")\b",RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(300));
    public string? LocalReply(string prompt,IEnumerable<Turn> history,bool english){
        var q=Normalize(prompt);
        if(Regex.IsMatch(q,Quick.Hello))return english?Quick.HiEn:Quick.HiVi;
        if(!english && Select(prompt,history) is {Summary:not null} topic &&
            Regex.IsMatch(q,Definition.Replace("{term}",topic.Match)))return topic.Summary;
        if(Regex.IsMatch(q,Quick.Number))
            q=history.Where(t=>t.Role=="user").Reverse().Select(t=>Normalize(t.Text)).FirstOrDefault(s=>!Regex.IsMatch(s,Quick.Hello))??"";
        return Regex.IsMatch(q,Quick.Count)?(english?Quick.GpoEn:Quick.GpoVi):null;
    }
    public Topic? Select(string prompt,IEnumerable<Turn> history){
        if(prompt.Length is 0 or >8000)return null;
        var q=Normalize(prompt);
        if(Matches(q,Deny))return null;
        foreach(var text in history.Where(m=>m.Role=="user"&&!Regex.IsMatch(Normalize(m.Text),Quick.Hello)).TakeLast(12).Reverse().Select(m=>Normalize(m.Text)).Prepend(q)){
            var parts=text.Split("[tai lieu]",2);
            var ask=parts[0].Trim();
            if(Matches(ask,Deny))return null;
            foreach(var section in parts){
                var topic=Topics.FirstOrDefault(t=>Matches(section.Trim(),t.Match));
                if(topic!=null)return topic;
            }
            if(!Regex.IsMatch(ask,Follow))break;
        }
        return null;
    }
    public string Reject(bool english)=>english?EnglishRefusal:Refusal;
}

internal static class ReferenceReader
{
    private static readonly HttpClient Http=new(new HttpClientHandler{
        AllowAutoRedirect=false,UseCookies=false,AutomaticDecompression=DecompressionMethods.GZip|DecompressionMethods.Deflate
    }){Timeout=TimeSpan.FromSeconds(6),MaxResponseContentBufferSize=1024*1024};
    internal static string? Extract(string html,string keyword,string question=""){
        string Clean(string input,string regex)=>Regex.Replace(input,regex," ",RegexOptions.Singleline|RegexOptions.IgnoreCase,TimeSpan.FromMilliseconds(400));
        html=Clean(html,@"^.*?<(?:main|article)\b[^>]*>");
        html=Clean(html,@"<(script|style|nav|header|footer|aside)\b[^>]*>.*?</\1>");
        var plain=Clean(WebUtility.HtmlDecode(Clean(html,"<[^>]*>")),@"\s+").Trim();
        var i=plain.IndexOf(keyword,StringComparison.OrdinalIgnoreCase);
        if(i<0||plain.Length-i<180||plain.Contains("Access Denied",StringComparison.OrdinalIgnoreCase))return null;
        var words=Regex.Matches(question.ToLowerInvariant(),@"\b[a-z][a-z0-9-]{3,31}\b")
            .Select(m=>m.Value).Except(new[]{"that","what","with","this","from","where","when","windows","server","trong","tren"})
            .Take(12).ToArray();
        int start=i,best=0;
        for(int p=i;p<plain.Length&&words.Length>0;p+=1500){
            var window=plain.Substring(p,Math.Min(1900,plain.Length-p));
            int score=words.Count(word=>window.Contains(word,StringComparison.OrdinalIgnoreCase));
            if(score>best){best=score;start=p;}
        }
        if(start>i+1900)return plain.Substring(i,800)+" ... "+plain.Substring(start,Math.Min(2900,plain.Length-start));
        return plain.Substring(i,Math.Min(3800,plain.Length-i));
    }
    public static async Task<string?> Read(Topic topic,CancellationToken ct,string question=""){
        if(topic.Url==null||!Scope.Rules.Topics.Contains(topic))return null;
        var url=new Uri(topic.Url);
        if(topic.Url!="https://www.mailenable.com/standard_edition.asp" &&
           (url.Scheme!="https"||url.Host is not ("learn.microsoft.com" or "www.rfc-editor.org")))return null;
        try{
            using var req=new HttpRequestMessage(HttpMethod.Get,url);
            req.Headers.UserAgent.ParseAdd("Jebtool/1.1");
            using var resp=await Http.SendAsync(req,ct);
            if(resp.StatusCode!=HttpStatusCode.OK||resp.Content.Headers.ContentType?.MediaType!="text/html")return null;
            return Extract(await resp.Content.ReadAsStringAsync(ct),topic.Title,question);
        }catch(Exception ex) when(!ct.IsCancellationRequested && ex is HttpRequestException or TaskCanceledException or RegexMatchTimeoutException or IOException){return null;}
    }
}
