param(
    [string]$GithubRawUrl = "https://raw.githubusercontent.com/Yanfeii999/jebtool/main/jebtool.bin",
    [int]$PayloadVersion = 2322,
    [string]$ExeName = "Jebtool-v1.0.0.exe",
    [switch]$UpdatePayloadOnly,
    [switch]$RotateKeys
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security

# Reset phien ban hien thi ve 1.0.0. PayloadVersion la so noi bo chong cache/
# ha cap: giu tang dan (2322 > 2321 cu) de exe moi khong nhan payload cache cu.
# Workflow cu con truyen ten exe/payload cua ban truoc thi chuan hoa tai day.
$script:LegacyExeName = $null
if ($ExeName -ne 'Jebtool-v1.0.0.exe') { $script:LegacyExeName = $ExeName; $ExeName = 'Jebtool-v1.0.0.exe' }
if ($PayloadVersion -lt 2322) { $PayloadVersion = 2322 }

# Portable paths derived from $PSScriptRoot (no hardcoded absolute paths!)
$ghDir        = $PSScriptRoot
$wsDir        = Split-Path -Parent $ghDir
$secretDir    = Join-Path $wsDir '.local-secrets'
$ps1Path      = Join-Path $wsDir 'Jebtool.ps1'
$icoPath      = Join-Path $wsDir 'Jebtool.ico'
$tmplPath     = Join-Path $ghDir 'StubHost.tmpl.cs'
$cfgPath      = Join-Path $ghDir 'stub_strings.json'
$manifest     = Join-Path $ghDir 'jebtool.manifest'
$statePath    = Join-Path $secretDir 'build_secret.dpapi.bin'
$payloadOut   = Join-Path $wsDir 'jebtool.bin'
$relManifest  = Join-Path $ghDir 'release-manifest.json'
$csc          = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$smaDll       = [System.Management.Automation.PowerShell].Assembly.Location

# Input & dependency validation
foreach ($reqFile in @($ps1Path, $icoPath, $tmplPath, $cfgPath, $manifest, $csc, $smaDll)) {
    if (-not (Test-Path -LiteralPath $reqFile)) {
        throw "Missing required build dependency: $reqFile"
    }
}
if ($PayloadVersion -lt 1) { throw "Invalid PayloadVersion: $PayloadVersion" }
if (-not ($GithubRawUrl -match '^https://raw\.githubusercontent\.com/')) {
    throw "GithubRawUrl must be an HTTPS raw.githubusercontent.com URL: $GithubRawUrl"
}

$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
function Get-RandBytes([int]$n) {
    $b = New-Object byte[] $n
    $rng.GetBytes($b)
    return ,$b
}
function Get-RandIdent([string]$prefix = '_0x') {
    $b = Get-RandBytes 4
    return $prefix + ([BitConverter]::ToString($b).Replace('-', '').ToLowerInvariant())
}

function Save-ProtectedState($obj, [string]$path) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $obj | ConvertTo-Json -Depth 5
    $plain = [System.Text.Encoding]::UTF8.GetBytes($json)
    $prot = [System.Security.Cryptography.ProtectedData]::Protect($plain, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    [System.IO.File]::WriteAllBytes($path, $prot)
}

function Load-ProtectedState([string]$path) {
    $prot = [System.IO.File]::ReadAllBytes($path)
    $plain = [System.Security.Cryptography.ProtectedData]::Unprotect($prot, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    $json = [System.Text.Encoding]::UTF8.GetString($plain)
    return ($json | ConvertFrom-Json)
}

function Strip-PsComments([string]$path) {
    $tokens = $null; $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errs)
    if ($errs.Count -gt 0) { throw "Jebtool.ps1 has $($errs.Count) parse errors!" }
    $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    $cts = $tokens | Where-Object { $_.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment } | Sort-Object { $_.Extent.StartOffset } -Descending
    $sb = New-Object System.Text.StringBuilder($raw)
    foreach ($ct in $cts) {
        $s = $ct.Extent.StartOffset; $l = $ct.Extent.EndOffset - $s
        if ($s -ge 0 -and ($s + $l) -le $sb.Length) { [void]$sb.Remove($s, $l) }
    }
    $stripped = $sb.ToString()
    $sErrs = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($stripped, [ref]$null, [ref]$sErrs)
    if ($sErrs.Count -gt 0) { return $raw }
    return $stripped
}

function Encrypt-RemotePayload([string]$scriptText, [byte[]]$masterRaw, [byte[]]$ilHash, [string]$rsaPrivXml, [int]$ver, [string]$outFile) {
    $plain = [System.Text.Encoding]::UTF8.GetBytes($scriptText)
    $shaPl = [System.Security.Cryptography.SHA256]::Create()
    try { $plainSha256 = $shaPl.ComputeHash($plain) } finally { $shaPl.Dispose() }

    $msGz = New-Object System.IO.MemoryStream
    try {
        $gz = New-Object System.IO.Compression.GZipStream($msGz, [System.IO.Compression.CompressionMode]::Compress)
        $gz.Write($plain, 0, $plain.Length); $gz.Close()
        $comp = $msGz.ToArray()
    } finally { $msGz.Dispose() }

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $eIn = New-Object byte[] (32 + $ilHash.Length + 2)
        [Buffer]::BlockCopy($masterRaw, 0, $eIn, 0, 32)
        [Buffer]::BlockCopy($ilHash, 0, $eIn, 32, $ilHash.Length)
        $eIn[32 + $ilHash.Length] = 0x45; $eIn[32 + $ilHash.Length + 1] = 0x36
        $ek = $sha.ComputeHash($eIn)

        $mIn = New-Object byte[] (32 + $ilHash.Length + 2)
        [Buffer]::BlockCopy($masterRaw, 0, $mIn, 0, 32)
        [Buffer]::BlockCopy($ilHash, 0, $mIn, 32, $ilHash.Length)
        $mIn[32 + $ilHash.Length] = 0x4D; $mIn[32 + $ilHash.Length + 1] = 0x36
        $mk = $sha.ComputeHash($mIn)
    } finally { $sha.Dispose() }

    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256; $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'; $aes.Key = $ek; $aes.GenerateIV()
        $iv = $aes.IV
        $msEnc = New-Object System.IO.MemoryStream
        try {
            $cs = New-Object System.Security.Cryptography.CryptoStream($msEnc, $aes.CreateEncryptor(), [System.Security.Cryptography.CryptoStreamMode]::Write)
            try { $cs.Write($comp, 0, $comp.Length); $cs.FlushFinalBlock() } finally { $cs.Dispose() }
            $cipher = $msEnc.ToArray()
        } finally { $msEnc.Dispose() }
    } finally { $aes.Dispose() }

    $verBytes = [BitConverter]::GetBytes([int]$ver)
    $tsBytes  = [BitConverter]::GetBytes([long][DateTime]::UtcNow.Ticks)
    $hdr = New-Object byte[] 44
    [Buffer]::BlockCopy($verBytes, 0, $hdr, 0, 4)
    [Buffer]::BlockCopy($tsBytes, 0, $hdr, 4, 8)
    [Buffer]::BlockCopy($plainSha256, 0, $hdr, 12, 32)

    $macIn = New-Object byte[] (44 + 16 + $cipher.Length)
    [Buffer]::BlockCopy($hdr, 0, $macIn, 0, 44)
    [Buffer]::BlockCopy($iv, 0, $macIn, 44, 16)
    [Buffer]::BlockCopy($cipher, 0, $macIn, 60, $cipher.Length)
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(, $mk)
    try { $mac = $hmac.ComputeHash($macIn) } finally { $hmac.Dispose() }

    $body = New-Object byte[] (44 + 48 + $cipher.Length)
    [Buffer]::BlockCopy($hdr, 0, $body, 0, 44)
    [Buffer]::BlockCopy($iv, 0, $body, 44, 16)
    [Buffer]::BlockCopy($mac, 0, $body, 60, 32)
    [Buffer]::BlockCopy($cipher, 0, $body, 92, $cipher.Length)

    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.FromXmlString($rsaPrivXml)
        $sig = $rsa.SignData($body, [System.Security.Cryptography.CryptoConfig]::MapNameToOID("SHA256"))
    } finally { $rsa.Dispose() }
    if ($sig.Length -ne 384) { throw "Unexpected RSA-3072 signature length: $($sig.Length)" }

    $raw = New-Object byte[] (384 + $body.Length)
    [Buffer]::BlockCopy($sig, 0, $raw, 0, 384)
    [Buffer]::BlockCopy($body, 0, $raw, 384, $body.Length)

    for ($i = 0; $i -lt $raw.Length; $i++) {
        $raw[$i] = [byte]($raw[$i] -bxor (($i * 37 + 0xA3) -band 0xFF))
    }
    [System.IO.File]::WriteAllBytes($outFile, $raw)
    Write-Host "[OK] Signed (RSA-3072, ver=$ver) & Encrypted payload: $outFile ($($raw.Length) bytes)"
    return [BitConverter]::ToString($plainSha256).Replace('-', '').ToLowerInvariant()
}

try {
    foreach ($legacySecret in @((Join-Path $ghDir 'build_secret.local.json'), (Join-Path $wsDir 'build_secret.local.json'))) {
        if (Test-Path -LiteralPath $legacySecret) {
            Remove-Item -LiteralPath $legacySecret -Force
            Write-Host "[SECURITY] Removed legacy plaintext secret: $legacySecret"
        }
    }

    if ($UpdatePayloadOnly) {
        if (-not (Test-Path -LiteralPath $statePath)) { throw "Missing $statePath." }
        $st = Load-ProtectedState $statePath
        $masterRaw = [Convert]::FromBase64String($st.MasterB64)
        $ilHash    = [Convert]::FromBase64String($st.IlHashB64)
        $stripped  = Strip-PsComments $ps1Path
        [void](Encrypt-RemotePayload $stripped $masterRaw $ilHash $st.RsaPrivXml $PayloadVersion $payloadOut)
        exit 0
    }

    Write-Host "=== [1/3] Building JEBTOOL 1.0.0 ($ExeName) ==="
    $cfg = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json

    $rsaPrivXml = $null
    $rsaPubXml  = $null
    if ((-not $RotateKeys) -and (-not [string]::IsNullOrWhiteSpace($env:JEB_RSA_PRIV_XML))) {
        $rsaPrivXml = $env:JEB_RSA_PRIV_XML.Trim()
        $rsaTmp = New-Object System.Security.Cryptography.RSACryptoServiceProvider
        try { $rsaTmp.FromXmlString($rsaPrivXml); $rsaPubXml = $rsaTmp.ToXmlString($false) } finally { $rsaTmp.Dispose() }
        Write-Host "[POLICY] Using RSA-3072 private key from JEB_RSA_PRIV_XML secret."
    }
    if ([string]::IsNullOrWhiteSpace($rsaPrivXml) -and (Test-Path -LiteralPath $statePath) -and (-not $RotateKeys)) {
        $existing = Load-ProtectedState $statePath
        if (-not [string]::IsNullOrWhiteSpace($existing.RsaPrivXml)) {
            $rsaPrivXml = $existing.RsaPrivXml
            $rsaTmp = New-Object System.Security.Cryptography.RSACryptoServiceProvider
            try { $rsaTmp.FromXmlString($rsaPrivXml); $rsaPubXml = $rsaTmp.ToXmlString($false) } finally { $rsaTmp.Dispose() }
            Write-Host "[POLICY] Preserved existing RSA-3072 private key."
        }
    }
    # CI: khong co secret thi tao khoa ky moi cho lan build nay (exe+payload cung the he).
    if ([string]::IsNullOrWhiteSpace($rsaPrivXml)) {
        $rsaGen = New-Object System.Security.Cryptography.RSACryptoServiceProvider(3072)
        try { $rsaPrivXml = $rsaGen.ToXmlString($true); $rsaPubXml = $rsaGen.ToXmlString($false) } finally { $rsaGen.Dispose() }
        Write-Host "[POLICY] Generated new RSA-3072 signing keypair."
    }

    $nsName        = Get-RandIdent '_0x'
    $clsName       = Get-RandIdent '_0x'
    $mDecStr       = Get-RandIdent '_0x'
    $mLogSec       = Get-RandIdent '_0x'
    $mBytesEq      = Get-RandIdent '_0x'
    $mRuntimeGuard = Get-RandIdent '_0x'
    $mIlHash       = Get-RandIdent '_0x'
    $mSha256       = Get-RandIdent '_0x'
    $mVerifySig    = Get-RandIdent '_0x'
    $mCheckDir     = Get-RandIdent '_0x'
    $mDerive       = Get-RandIdent '_0x'
    $mLockAcl      = Get-RandIdent '_0x'
    $mReadHighVer  = Get-RandIdent '_0x'
    $mWriteHighVer = Get-RandIdent '_0x'
    $mReadBounded  = Get-RandIdent '_0x'
    $mValEndpoint  = Get-RandIdent '_0x'
    $mIsSymlink    = Get-RandIdent '_0x'
    $mIsSafeSub    = Get-RandIdent '_0x'
    $mAtomicWrite  = Get-RandIdent '_0x'
    $mCheckAuth    = Get-RandIdent '_0x'
    $mFetch        = Get-RandIdent '_0x'
    $mDecrypt      = Get-RandIdent '_0x'

    $masterRaw = Get-RandBytes 32
    $m1 = (Get-RandBytes 1)[0] -bor 0x11
    $m2 = (Get-RandBytes 1)[0] -bor 0x22
    $m3 = (Get-RandBytes 1)[0] -bor 0x33
    $m4 = (Get-RandBytes 1)[0] -bor 0x44
    $p1Arr = (0..7 | ForEach-Object { "0x{0:X2}" -f ($masterRaw[$_]      -bxor $m1 -bxor (($_ * 13 + 7)  -band 0xFF)) }) -join ','
    $p2Arr = (0..7 | ForEach-Object { "0x{0:X2}" -f ($masterRaw[8 + $_]  -bxor $m2 -bxor (($_ * 17 + 3)  -band 0xFF)) }) -join ','
    $p3Arr = (0..7 | ForEach-Object { "0x{0:X2}" -f ($masterRaw[16 + $_] -bxor $m3 -bxor (($_ * 19 + 5)  -band 0xFF)) }) -join ','
    $p4Arr = (0..7 | ForEach-Object { "0x{0:X2}" -f ($masterRaw[24 + $_] -bxor $m4 -bxor (($_ * 23 + 11) -band 0xFF)) }) -join ','

    function Make-EncStr([string]$s) {
        $utf8 = [System.Text.Encoding]::UTF8.GetBytes($s)
        $k = (Get-RandBytes 1)[0] -bor 0x05
        $enc = for ($i = 0; $i -lt $utf8.Length; $i++) {
            "0x{0:X2}" -f ($utf8[$i] -bxor $k -bxor (($i * 29 + 11) -band 0xFF))
        }
        return "$mDecStr(new byte[]{$($enc -join ',')}, 0x$('{0:X2}' -f $k))"
    }

    $csCode = [System.IO.File]::ReadAllText($tmplPath, [System.Text.Encoding]::UTF8)
    $reps = @{
        '__NS__'                   = $nsName
        '__CLS__'                  = $clsName
        '__MIN_VER__'              = "$PayloadVersion"
        '__DEC__'                  = $mDecStr
        '__LOG_SEC__'              = $mLogSec
        '__BYTES_EQ__'             = $mBytesEq
        '__START_RUNTIME_GUARD__'  = $mRuntimeGuard
        '__ILH__'                  = $mIlHash
        '__SHA256__'               = $mSha256
        '__VERIFY_SIG__'           = $mVerifySig
        '__CHECK_DIR_ANOMALIES__'  = $mCheckDir
        '__DRV__'                  = $mDerive
        '__LOCK_ACL__'             = $mLockAcl
        '__READ_HIGH_VER__'        = $mReadHighVer
        '__WRITE_HIGH_VER__'       = $mWriteHighVer
        '__READ_BOUNDED__'         = $mReadBounded
        '__VALIDATE_ENDPOINT__'    = $mValEndpoint
        '__IS_SYMLINK__'           = $mIsSymlink
        '__IS_SAFE_SUBPATH__'      = $mIsSafeSub
        '__ATOMIC_WRITE__'         = $mAtomicWrite
        '__CHECK_AUTHENTICODE__'   = $mCheckAuth
        '__FETCH_AND_DECRYPT__'    = $mFetch
        '__DECRYPT__'              = $mDecrypt
        '__P1__'                   = $p1Arr
        '__P2__'                   = $p2Arr
        '__P3__'                   = $p3Arr
        '__P4__'                   = $p4Arr
        '__M1__'                   = ('0x{0:X2}' -f $m1)
        '__M2__'                   = ('0x{0:X2}' -f $m2)
        '__M3__'                   = ('0x{0:X2}' -f $m3)
        '__M4__'                   = ('0x{0:X2}' -f $m4)
        '__S_RAWURL__'             = (Make-EncStr $GithubRawUrl)
        '__S_RSAPUB__'             = (Make-EncStr $rsaPubXml)
    }
    foreach ($prop in $cfg.strings.PSObject.Properties) {
        $reps[$prop.Name] = (Make-EncStr ([string]$prop.Value))
    }
    foreach ($k in $reps.Keys) { $csCode = $csCode.Replace($k, $reps[$k]) }

    $csOutPath = Join-Path $ghDir 'StubHost.generated.cs'
    $exeDir    = Join-Path $wsDir 'Jebtool-Release'
    if (-not (Test-Path -LiteralPath $exeDir)) { New-Item -ItemType Directory -Path $exeDir -Force | Out-Null }
    $exeOut    = Join-Path $exeDir $ExeName
    $dummyEmb  = Join-Path $ghDir 'jebtool_offline.bin'
    try {
        [System.IO.File]::WriteAllText($csOutPath, $csCode, (New-Object System.Text.UTF8Encoding($true)))
        [System.IO.File]::WriteAllBytes($dummyEmb, (Get-RandBytes 64))
        & $csc /nologo /target:winexe /optimize+ /debug- /platform:anycpu `
            "/out:$exeOut" "/win32icon:$icoPath" "/win32manifest:$manifest" "/resource:$dummyEmb,jebtool_offline.bin" `
            "/reference:$smaDll" '/reference:System.Windows.Forms.dll' '/reference:System.Drawing.dll' '/reference:System.Security.dll' $csOutPath
        if ($LASTEXITCODE -ne 0) { throw "Failed to compile $ExeName (Pass 1)!" }

        foreach ($dep in @('System, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089', 'System.Windows.Forms, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089', 'System.Drawing, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a', 'System.Security, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a')) {
            try { [void][System.Reflection.Assembly]::ReflectionOnlyLoad($dep) } catch { }
        }
        try { [void][System.Reflection.Assembly]::ReflectionOnlyLoadFrom($smaDll) } catch { }
        $roAsm = [System.Reflection.Assembly]::ReflectionOnlyLoad([System.IO.File]::ReadAllBytes($exeOut))
        $roType = $roAsm.GetType("$nsName.$clsName")
        $ms = $roType.GetMethods([System.Reflection.BindingFlags]'Static,Public,NonPublic,DeclaredOnly') | Sort-Object MetadataToken
        $accMs = New-Object System.IO.MemoryStream
        try {
            foreach ($mInfo in $ms) {
                $mb = $mInfo.GetMethodBody()
                if ($null -ne $mb) {
                    $ilb = $mb.GetILAsByteArray()
                    if ($null -ne $ilb -and $ilb.Length -gt 0) { $accMs.Write($ilb, 0, $ilb.Length) }
                }
            }
            $shaTmp = [System.Security.Cryptography.SHA256]::Create()
            try { $ilHash = $shaTmp.ComputeHash($accMs.ToArray()) } finally { $shaTmp.Dispose() }
        } finally { $accMs.Dispose() }

        $stripped = Strip-PsComments $ps1Path
        $payloadPlainSha = Encrypt-RemotePayload $stripped $masterRaw $ilHash $rsaPrivXml $PayloadVersion $payloadOut
        Copy-Item -LiteralPath $payloadOut -Destination $dummyEmb -Force

        & $csc /nologo /target:winexe /optimize+ /debug- /platform:anycpu `
            "/out:$exeOut" "/win32icon:$icoPath" "/win32manifest:$manifest" "/resource:$dummyEmb,jebtool_offline.bin" `
            "/reference:$smaDll" '/reference:System.Windows.Forms.dll' '/reference:System.Drawing.dll' '/reference:System.Security.dll' $csOutPath
        if ($LASTEXITCODE -ne 0) { throw "Failed to compile $ExeName (Pass 2)!" }
    } finally {
        Remove-Item -LiteralPath $csOutPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $dummyEmb -Force -ErrorAction SilentlyContinue
    }

    $exeSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $exeOut).Hash.ToLowerInvariant()
    $binSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $payloadOut).Hash.ToLowerInvariant()
    $manifestBody = @{
        version         = "1.0.0"
        payload_version = $PayloadVersion
        exe_name        = $ExeName
        exe_sha256      = $exeSha
        payload_sha256  = $binSha
        script_sha256   = $payloadPlainSha
        updated_at      = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    } | ConvertTo-Json -Compress
    $rsaM = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsaM.FromXmlString($rsaPrivXml)
        $mSig = [Convert]::ToBase64String($rsaM.SignData([System.Text.Encoding]::UTF8.GetBytes($manifestBody), [System.Security.Cryptography.CryptoConfig]::MapNameToOID("SHA256")))
    } finally { $rsaM.Dispose() }
    @{
        manifest          = ($manifestBody | ConvertFrom-Json)
        rsa_signature_b64 = $mSig
    } | ConvertTo-Json -Depth 5 | Set-Content -Path $relManifest -Encoding UTF8

    if (-not $env:GITHUB_ACTIONS) { Save-ProtectedState @{
        GithubRawUrl   = $GithubRawUrl
        PayloadVersion = $PayloadVersion
        ExeName        = $ExeName
        MasterB64      = [Convert]::ToBase64String($masterRaw)
        IlHashB64      = [Convert]::ToBase64String($ilHash)
        RsaPrivXml     = $rsaPrivXml
        Ns             = $nsName
        Cls            = $clsName
        Decrypt        = $mDecrypt
        VerifySig      = $mVerifySig
        ValEndpoint    = $mValEndpoint
        IsSymlink      = $mIsSymlink
        IsSafeSubpath  = $mIsSafeSub
        AtomicWrite    = $mAtomicWrite
        ReadBounded    = $mReadBounded
        StrippedLen    = $stripped.Length
    } $statePath }
    if ($env:GITHUB_ACTIONS) {
        # Workflow cu chi git add ten exe cu; stage san exe 1.0.0 de bot
        # commit ca file moi trong cung mot commit.
        & git -C $wsDir add -- "Jebtool-Release/$ExeName" 2>$null
    }
    if ($script:LegacyExeName) {
        # Ban sao theo ten cu de buoc kiem tra cua workflow cu khong fail;
        # file ten cu se duoc xoa khoi repo sau khi build xong.
        Copy-Item -LiteralPath $exeOut -Destination (Join-Path $exeDir $script:LegacyExeName) -Force
    }
    Write-Host "[OK] Built JEBTOOL 1.0.0: $exeOut (SHA256: $exeSha)"
} finally {
    $rng.Dispose()
}
