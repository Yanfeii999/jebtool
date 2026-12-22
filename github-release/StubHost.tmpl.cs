using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Net;
using System.Net.Security;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Jebtool")]
[assembly: AssemblyDescription("Jebtool - Quan tri Active Directory & Windows Server")]
[assembly: AssemblyProduct("Jebtool")]
[assembly: AssemblyCopyright("Copyright (c) 2026 Jebtool")]
[assembly: AssemblyVersion("2.3.2.0")]
[assembly: AssemblyFileVersion("2.3.2.0")]

namespace __NS__ {
    internal static class __CLS__ {
        private const int MIN_PAYLOAD_VER = __MIN_VER__;
        private const int MAX_DOWNLOAD_BYTES = 4 * 1024 * 1024;      // 4 MB cap
        private const int MAX_DECOMPRESSED_BYTES = 8 * 1024 * 1024;  // 8 MB GZip bomb cap
        private static byte[] _startupIlHash;
        private static string _secLogPath;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetDefaultDllDirectories(uint directoryFlags);

        private static bool __IS_SYMLINK__(string path) {
            try {
                if (File.Exists(path) || Directory.Exists(path)) {
                    return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;
                }
            } catch { }
            return false;
        }

        private static bool __IS_SAFE_SUBPATH__(string baseDir, string targetPath) {
            string fullBase = Path.GetFullPath(baseDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            string fullTarget = Path.GetFullPath(targetPath);
            return fullTarget.StartsWith(fullBase, StringComparison.OrdinalIgnoreCase);
        }

        private static void __ATOMIC_WRITE__(string dir, string destPath, byte[] data) {
            if (__IS_SYMLINK__(dir) || __IS_SYMLINK__(destPath)) {
                throw new InvalidOperationException("Symlink/reparse point detected in cache path.");
            }
            if (!__IS_SAFE_SUBPATH__(dir, destPath)) {
                throw new InvalidOperationException("Path traversal detected in cache path.");
            }
            string tmpPath = destPath + ".tmp." + Guid.NewGuid().ToString("N");
            File.WriteAllBytes(tmpPath, data);
            __LOCK_ACL__(dir, tmpPath);
            if (File.Exists(destPath)) {
                File.Replace(tmpPath, destPath, null, true);
            } else {
                File.Move(tmpPath, destPath);
            }
            __LOCK_ACL__(dir, destPath);
        }

        private static void __CHECK_AUTHENTICODE__(string exePath) {
            try {
                if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath)) return;
                X509Certificate cert = X509Certificate.CreateFromSignedFile(exePath);
                if (cert != null) {
                    __LOG_SEC__("AUTHENTICODE_OK", "Publisher: " + cert.Subject);
                }
            } catch {
                __LOG_SEC__("AUTHENTICODE_WARN", "EXE has no valid Authenticode PE signature.");
            }
        }

        private static string __DEC__(byte[] d, byte k) {
            byte[] o = new byte[d.Length];
            for (int i = 0; i < d.Length; i++) {
                o[i] = (byte)(d[i] ^ k ^ ((i * 29 + 11) & 0xFF));
            }
            return Encoding.UTF8.GetString(o);
        }

        private static void __LOG_SEC__(string evt, string detail) {
            try {
                if (string.IsNullOrEmpty(_secLogPath)) {
                    string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), __S_CACHEDIR__);
                    if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                    _secLogPath = Path.Combine(dir, "security.log");
                }
                string line = string.Format("[{0:yyyy-MM-dd HH:mm:ss}Z] [{1}] {2}{3}", DateTime.UtcNow, evt, detail, Environment.NewLine);
                File.AppendAllText(_secLogPath, line, Encoding.UTF8);
            } catch { }
        }

        private static bool __BYTES_EQ__(byte[] a, byte[] b) {
            if (a == null || b == null || a.Length != b.Length) return false;
            int diff = 0;
            for (int i = 0; i < a.Length; i++) diff |= (a[i] ^ b[i]);
            return diff == 0;
        }

        private static void __START_RUNTIME_GUARD__() {
            _startupIlHash = __ILH__();
            Thread t = new Thread(delegate() {
                while (true) {
                    try {
                        Thread.Sleep(5000);
                        byte[] cur = __ILH__();
                        if (!__BYTES_EQ__(_startupIlHash, cur)) {
                            __LOG_SEC__("RUNTIME_TAMPER", "Detected runtime IL hash mismatch.");
                        }
                    } catch { }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private static byte[] __ILH__() {
            MethodInfo[] ms = typeof(__CLS__).GetMethods(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
            Array.Sort(ms, delegate(MethodInfo x, MethodInfo y) { return x.MetadataToken.CompareTo(y.MetadataToken); });
            using (MemoryStream acc = new MemoryStream()) {
                for (int i = 0; i < ms.Length; i++) {
                    MethodBody mb = ms[i].GetMethodBody();
                    if (mb != null) {
                        byte[] il = mb.GetILAsByteArray();
                        if (il != null && il.Length > 0) acc.Write(il, 0, il.Length);
                    }
                }
                using (SHA256 sha = SHA256.Create()) {
                    return sha.ComputeHash(acc.ToArray());
                }
            }
        }

        private static byte[] __SHA256__(byte[] data) {
            using (SHA256 sha = SHA256.Create()) {
                return sha.ComputeHash(data);
            }
        }

        private static bool __VERIFY_SIG__(byte[] data, int offset, int count, byte[] sig) {
            try {
                string pubXml = __S_RSAPUB__;
                using (RSACryptoServiceProvider rsa = new RSACryptoServiceProvider()) {
                    rsa.FromXmlString(pubXml);
                    byte[] body = new byte[count];
                    Buffer.BlockCopy(data, offset, body, 0, count);
                    return rsa.VerifyData(body, CryptoConfig.MapNameToOID("SHA256"), sig);
                }
            } catch {
                return false;
            }
        }

        private static void __CHECK_DIR_ANOMALIES__(string exeDir) {
            try {
                if (string.IsNullOrEmpty(exeDir) || !Directory.Exists(exeDir)) return;
                string[] dlls = Directory.GetFiles(exeDir, "*.dll", SearchOption.TopDirectoryOnly);
                if (dlls.Length > 0) {
                    __LOG_SEC__("MOD_DETECT", "Detected " + dlls.Length + " local DLL(s) next to EXE (monitoring only).");
                }
            } catch { }
        }

        private static void __DRV__(byte[] ilh, out byte[] ek, out byte[] mk) {
            byte[] a = new byte[] { __P1__ };
            byte[] b = new byte[] { __P2__ };
            byte[] c = new byte[] { __P3__ };
            byte[] d = new byte[] { __P4__ };
            byte[] m = new byte[32];
            try {
                for (int i = 0; i < 8; i++) {
                    m[i]      = (byte)(a[i] ^ __M1__ ^ ((i * 13 + 7) & 0xFF));
                    m[8 + i]  = (byte)(b[i] ^ __M2__ ^ ((i * 17 + 3) & 0xFF));
                    m[16 + i] = (byte)(c[i] ^ __M3__ ^ ((i * 19 + 5) & 0xFF));
                    m[24 + i] = (byte)(d[i] ^ __M4__ ^ ((i * 23 + 11) & 0xFF));
                }

                using (SHA256 sha = SHA256.Create()) {
                    byte[] eIn = new byte[32 + ilh.Length + 2];
                    Buffer.BlockCopy(m, 0, eIn, 0, 32);
                    Buffer.BlockCopy(ilh, 0, eIn, 32, ilh.Length);
                    eIn[32 + ilh.Length] = 0x45;
                    eIn[32 + ilh.Length + 1] = 0x36;
                    ek = sha.ComputeHash(eIn);
                    Array.Clear(eIn, 0, eIn.Length);

                    byte[] mIn = new byte[32 + ilh.Length + 2];
                    Buffer.BlockCopy(m, 0, mIn, 0, 32);
                    Buffer.BlockCopy(ilh, 0, mIn, 32, ilh.Length);
                    mIn[32 + ilh.Length] = 0x4D;
                    mIn[32 + ilh.Length + 1] = 0x36;
                    mk = sha.ComputeHash(mIn);
                    Array.Clear(mIn, 0, mIn.Length);
                }
            } finally {
                Array.Clear(m, 0, m.Length);
            }
        }

        private static void __LOCK_ACL__(string dirPath, string filePath) {
            try {
                SecurityIdentifier curUser = WindowsIdentity.GetCurrent().User;
                SecurityIdentifier sysSid = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
                if (!string.IsNullOrEmpty(dirPath) && Directory.Exists(dirPath)) {
                    DirectorySecurity ds = new DirectorySecurity();
                    ds.SetAccessRuleProtection(true, false);
                    ds.AddAccessRule(new FileSystemAccessRule(curUser, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                    ds.AddAccessRule(new FileSystemAccessRule(sysSid, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                    Directory.SetAccessControl(dirPath, ds);
                }
                if (!string.IsNullOrEmpty(filePath) && File.Exists(filePath)) {
                    FileSecurity fs = new FileSecurity();
                    fs.SetAccessRuleProtection(true, false);
                    fs.AddAccessRule(new FileSystemAccessRule(curUser, FileSystemRights.FullControl, AccessControlType.Allow));
                    fs.AddAccessRule(new FileSystemAccessRule(sysSid, FileSystemRights.FullControl, AccessControlType.Allow));
                    File.SetAccessControl(filePath, fs);
                }
            } catch { }
        }

        private static int __READ_HIGH_VER__(string verFile, byte[] entropy) {
            try {
                if (File.Exists(verFile)) {
                    byte[] raw = ProtectedData.Unprotect(File.ReadAllBytes(verFile), entropy, DataProtectionScope.CurrentUser);
                    if (raw != null && raw.Length == 4) {
                        int v = BitConverter.ToInt32(raw, 0);
                        return v > MIN_PAYLOAD_VER ? v : MIN_PAYLOAD_VER;
                    }
                }
            } catch { }
            return MIN_PAYLOAD_VER;
        }

        private static void __WRITE_HIGH_VER__(string dir, string verFile, int ver, byte[] entropy) {
            try {
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                byte[] prot = ProtectedData.Protect(BitConverter.GetBytes(ver), entropy, DataProtectionScope.CurrentUser);
                File.WriteAllBytes(verFile, prot);
                __LOCK_ACL__(dir, verFile);
            } catch { }
        }

        private static byte[] __READ_BOUNDED__(Stream s, int maxBytes) {
            using (MemoryStream ms = new MemoryStream()) {
                byte[] buf = new byte[16384];
                int total = 0;
                int n;
                while ((n = s.Read(buf, 0, buf.Length)) > 0) {
                    total += n;
                    if (total > maxBytes) {
                        throw new InvalidOperationException("Payload size exceeds security limit (" + maxBytes + " bytes).");
                    }
                    ms.Write(buf, 0, n);
                }
                return ms.ToArray();
            }
        }

        private static bool __VALIDATE_ENDPOINT__(string url) {
            Uri uri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri)) return false;
            if (!string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase)) return false;
            if (!string.Equals(uri.Host, "raw.githubusercontent.com", StringComparison.OrdinalIgnoreCase)) return false;
            return true;
        }

        private static string __FETCH_AND_DECRYPT__() {
            string cacheDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), __S_CACHEDIR__);
            string cacheFile = Path.Combine(cacheDir, __S_CACHEFILE__);
            string verFile = cacheFile + ".ver";
            byte[] dpapiEntropy = Encoding.UTF8.GetBytes(__S_CACHEDIR__ + __S_CACHEFILE__ + "v232");
            int minAllowedVer = __READ_HIGH_VER__(verFile, dpapiEntropy);

            // 1) Online Update: Strict TLS 1.2 + CRL + HTTPS host pin + no auto-redirect + 4MB cap
            try {
                string url = __S_RAWURL__;
                if (!__VALIDATE_ENDPOINT__(url)) {
                    throw new InvalidOperationException("Untrusted update endpoint.");
                }
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072; // TLS 1.2 only
                ServicePointManager.CheckCertificateRevocationList = true;
                ServicePointManager.ServerCertificateValidationCallback = delegate(object sender, X509Certificate cert, X509Chain chain, SslPolicyErrors sslPolicyErrors) {
                    return sslPolicyErrors == SslPolicyErrors.None;
                };

                string sep = url.IndexOf('?') >= 0 ? "&_t=" : "?_t=";
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url + sep + DateTime.UtcNow.Ticks);
                req.Method = "GET";
                req.UserAgent = __S_UA__;
                req.AllowAutoRedirect = false;
                req.Timeout = 8000;
                req.ReadWriteTimeout = 8000;
                req.CachePolicy = new System.Net.Cache.HttpRequestCachePolicy(System.Net.Cache.HttpRequestCacheLevel.NoCacheNoStore);
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse()) {
                    if (resp.StatusCode != HttpStatusCode.OK) {
                        throw new InvalidOperationException("Unexpected HTTP status: " + (int)resp.StatusCode);
                    }
                    if (resp.ContentLength > MAX_DOWNLOAD_BYTES) {
                        throw new InvalidOperationException("Remote payload exceeds size cap.");
                    }
                    using (Stream s = resp.GetResponseStream()) {
                        if (s != null) {
                            byte[] online = __READ_BOUNDED__(s, MAX_DOWNLOAD_BYTES);
                            int verifiedVer;
                            string dec = __DECRYPT__(online, minAllowedVer, out verifiedVer);
                            try {
                                using (Mutex mtx = new Mutex(false, "Local\\Jebtool_Update_Lock")) {
                                    if (mtx.WaitOne(3000)) {
                                        try {
                                            if (!Directory.Exists(cacheDir)) Directory.CreateDirectory(cacheDir);
                                            byte[] protectedCache = ProtectedData.Protect(online, dpapiEntropy, DataProtectionScope.CurrentUser);
                                            __ATOMIC_WRITE__(cacheDir, cacheFile, protectedCache);
                                            if (verifiedVer > minAllowedVer) {
                                                __WRITE_HIGH_VER__(cacheDir, verFile, verifiedVer, dpapiEntropy);
                                            }
                                        } finally { mtx.ReleaseMutex(); }
                                    }
                                }
                            } catch { }
                            __LOG_SEC__("UPDATE_OK", "Verified online payload v" + verifiedVer);
                            return dec;
                        }
                    }
                }
            } catch (Exception ex) {
                __LOG_SEC__("UPDATE_ROLLBACK", "Online update rejected/unavailable, rolling back: " + ex.Message);
            }

            // 2) SecureRecovery Fallback #1: DPAPI + ACL-protected local cache (anti-symlink + anti-traversal)
            try {
                if (File.Exists(cacheFile) && !__IS_SYMLINK__(cacheDir) && !__IS_SYMLINK__(cacheFile) && __IS_SAFE_SUBPATH__(cacheDir, cacheFile)) {
                    FileInfo fi = new FileInfo(cacheFile);
                    if (fi.Length <= MAX_DOWNLOAD_BYTES + 4096) {
                        byte[] protectedCached = File.ReadAllBytes(cacheFile);
                        byte[] cached = ProtectedData.Unprotect(protectedCached, dpapiEntropy, DataProtectionScope.CurrentUser);
                        int cachedVer;
                        string dec = __DECRYPT__(cached, minAllowedVer, out cachedVer);
                        __LOG_SEC__("RECOVERY_CACHE", "Loaded verified cache payload v" + cachedVer);
                        return dec;
                    }
                }
            } catch (Exception ex) {
                __LOG_SEC__("CACHE_REJECTED", "Cache verification failed, rolling back to embedded payload: " + ex.Message);
            }

            // 3) SecureRecovery Fallback #2: Embedded signed payload inside EXE
            Assembly asm = Assembly.GetExecutingAssembly();
            using (Stream es = asm.GetManifestResourceStream(__S_EMBRES__)) {
                if (es != null) {
                    byte[] emb = __READ_BOUNDED__(es, MAX_DOWNLOAD_BYTES);
                    int embVer;
                    string dec = __DECRYPT__(emb, MIN_PAYLOAD_VER, out embVer);
                    __LOG_SEC__("RECOVERY_EMBEDDED", "Loaded verified embedded payload v" + embVer);
                    return dec;
                }
            }

            throw new InvalidOperationException(__S_NETERR__);
        }

        private static string __DECRYPT__(byte[] blob, int minVer, out int payloadVer) {
            // Format after un-XOR:
            // [384-byte RSA-3072 sig][4-byte ver][8-byte utcTicks][32-byte payloadSha256][16-byte IV][32-byte HMAC][ciphertext]
            const int sigLen = 384;
            const int hdrLen = 44;
            if (blob == null || blob.Length < sigLen + hdrLen + 48 || blob.Length > MAX_DOWNLOAD_BYTES) {
                throw new InvalidOperationException(__S_BADDATA__);
            }

            byte[] raw = new byte[blob.Length];
            for (int i = 0; i < blob.Length; i++) {
                raw[i] = (byte)(blob[i] ^ ((i * 37 + 0xA3) & 0xFF));
            }

            // 1) SignatureVerifier: RSA-3072 verification FIRST
            byte[] sig = new byte[sigLen];
            Buffer.BlockCopy(raw, 0, sig, 0, sigLen);
            if (!__VERIFY_SIG__(raw, sigLen, raw.Length - sigLen, sig)) {
                __LOG_SEC__("SIG_FAIL", "RSA-3072 signature verification failed.");
                throw new InvalidOperationException(__S_TAMPER__);
            }

            // 2) UpdateSecurity: Anti-downgrade / anti-replay check
            payloadVer = BitConverter.ToInt32(raw, sigLen);
            if (payloadVer < minVer || payloadVer < MIN_PAYLOAD_VER) {
                __LOG_SEC__("DOWNGRADE_BLOCKED", "Blocked payload v" + payloadVer + " < minAllowed v" + Math.Max(minVer, MIN_PAYLOAD_VER));
                throw new InvalidOperationException(__S_TAMPER__);
            }

            byte[] expectedSha256 = new byte[32];
            Buffer.BlockCopy(raw, sigLen + 12, expectedSha256, 0, 32);

            int off = sigLen + hdrLen;
            byte[] iv = new byte[16];
            byte[] mac = new byte[32];
            int cLen = raw.Length - off - 48;
            byte[] cipher = new byte[cLen];
            Buffer.BlockCopy(raw, off, iv, 0, 16);
            Buffer.BlockCopy(raw, off + 16, mac, 0, 32);
            Buffer.BlockCopy(raw, off + 48, cipher, 0, cLen);

            byte[] ilh = __ILH__();
            byte[] ek = null, mk = null;
            try {
                __DRV__(ilh, out ek, out mk);

                byte[] macIn = new byte[hdrLen + 16 + cLen];
                Buffer.BlockCopy(raw, sigLen, macIn, 0, hdrLen);
                Buffer.BlockCopy(iv, 0, macIn, hdrLen, 16);
                Buffer.BlockCopy(cipher, 0, macIn, hdrLen + 16, cLen);
                using (HMACSHA256 h = new HMACSHA256(mk)) {
                    byte[] exp = h.ComputeHash(macIn);
                    if (!__BYTES_EQ__(mac, exp)) {
                        __LOG_SEC__("HMAC_FAIL", "HMAC-SHA256 / IL-Hash mismatch.");
                        throw new InvalidOperationException(__S_TAMPER__);
                    }
                }

                byte[] comp;
                using (Aes aes = Aes.Create()) {
                    aes.KeySize = 256;
                    aes.Mode = CipherMode.CBC;
                    aes.Padding = PaddingMode.PKCS7;
                    aes.Key = ek;
                    aes.IV = iv;
                    using (MemoryStream ms = new MemoryStream()) {
                        using (CryptoStream cs = new CryptoStream(ms, aes.CreateDecryptor(), CryptoStreamMode.Write)) {
                            cs.Write(cipher, 0, cipher.Length);
                            cs.FlushFinalBlock();
                        }
                        comp = ms.ToArray();
                    }
                }

                // 3) Bounded GZip decompression (prevents GZip bomb DoS)
                byte[] plainBytes;
                using (MemoryStream inMs = new MemoryStream(comp))
                using (GZipStream gz = new GZipStream(inMs, CompressionMode.Decompress)) {
                    plainBytes = __READ_BOUNDED__(gz, MAX_DECOMPRESSED_BYTES);
                }

                // 4) CodeIntegrityGuard: Verify decrypted payload SHA-256 against signed header
                byte[] actualSha256 = __SHA256__(plainBytes);
                if (!__BYTES_EQ__(actualSha256, expectedSha256)) {
                    __LOG_SEC__("PAYLOAD_SHA_FAIL", "Decrypted payload SHA-256 mismatch.");
                    throw new InvalidOperationException(__S_TAMPER__);
                }

                return Encoding.UTF8.GetString(plainBytes);
            } finally {
                if (ilh != null) Array.Clear(ilh, 0, ilh.Length);
                if (ek != null) Array.Clear(ek, 0, ek.Length);
                if (mk != null) Array.Clear(mk, 0, mk.Length);
            }
        }

        [STAThread]
        static int Main(string[] args) {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            int state = 0x1A;
            string scriptText = null;
            string exeDir = null;

            try {
                while (state != 0x9F) {
                    switch (state) {
                        case 0x1A:
                            try { SetDefaultDllDirectories(0x00000800); } catch { } // LOAD_LIBRARY_SEARCH_SYSTEM32
                            string exeLoc = Assembly.GetExecutingAssembly().Location;
                            exeDir = Path.GetDirectoryName(exeLoc);
                            __CHECK_AUTHENTICODE__(exeLoc);
                            __CHECK_DIR_ANOMALIES__(exeDir);
                            __START_RUNTIME_GUARD__();
                            state = 0x2B;
                            break;

                        case 0x2B:
                            scriptText = __FETCH_AND_DECRYPT__();
                            if (!string.IsNullOrEmpty(exeDir) && Directory.Exists(exeDir)) {
                                Directory.SetCurrentDirectory(exeDir);
                            }
                            state = 0x7E;
                            break;

                        case 0x7E:
                            // No ExecutionPolicy Bypass required for in-process Runspace.AddScript
                            InitialSessionState iss = InitialSessionState.CreateDefault2();
                            using (Runspace rs = RunspaceFactory.CreateRunspace(iss)) {
                                rs.ApartmentState = System.Threading.ApartmentState.STA;
                                rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
                                rs.Open();
                                rs.SessionStateProxy.SetVariable(__S_PSROOT__, exeDir);
                                using (PowerShell ps = PowerShell.Create()) {
                                    ps.Runspace = rs;
                                    ps.AddScript(scriptText);
                                    scriptText = null;
                                    GC.Collect();
                                    ps.Invoke();

                                    if (ps.HadErrors && ps.Streams.Error.Count > 0) {
                                        StringBuilder sb = new StringBuilder();
                                        for (int i = 0; i < Math.Min(3, ps.Streams.Error.Count); i++) {
                                            Exception exErr = ps.Streams.Error[i].Exception;
                                            sb.AppendLine(exErr != null ? exErr.Message : ps.Streams.Error[i].ToString());
                                        }
                                        MessageBox.Show(
                                            __S_RUNERR__ + sb.ToString(),
                                            __S_RUNTIT__,
                                            MessageBoxButtons.OK,
                                            MessageBoxIcon.Error
                                        );
                                        return 1;
                                    }
                                }
                            }
                            state = 0x9F;
                            break;
                    }
                }
                return 0;
            } catch (Exception ex) {
                __LOG_SEC__("SAFE_MODE", ex.Message);
                MessageBox.Show(
                    "JEBTOOL SAFE MODE\r\n\r\n" + __S_STERR__ + ex.Message + "\r\n\r\nLog: " + (_secLogPath ?? ""),
                    __S_STTIT__,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning
                );
                return 1;
            }
        }
    }
}
