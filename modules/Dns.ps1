# Windows DNS. Keep the actual CIM instance with each grid row, including after sorting.
[void](Add-Label $tabDns "Bản ghi DNS" 12 8 310 $true 24)
$dnsCount = Add-JebHint $tabDns "Chọn máy chủ rồi tải vùng DNS." 316 10 300 22
$script:dnsServer = Add-JebText $tabDns "Máy chủ (trống = máy này)" 12 38 200 ""
$script:dnsZone = Add-JebCombo $tabDns "Vùng DNS" 222 38 200 @() $true
$btnDnsZones = Add-Button $tabDns "Tải vùng" 432 54 88 30
$dnsRefresh = Add-Button $tabDns "Làm mới" 528 54 88 30
$dnsQuery = Add-JebText $tabDns "Tìm theo tên hoặc nội dung" 12 92 248
$dnsTypes = @("A","AAAA","CNAME","MX","TXT","PTR","NS","SRV")
$dnsFilter = Add-JebCombo $tabDns "Lọc loại" 270 92 110 (@("Tất cả")+$dnsTypes)
$dnsEdit = Add-Button $tabDns "Sửa dòng" 392 108 108 30
$btnDnsDelete = Add-Button $tabDns "Xóa dòng" 508 108 108 30
$script:dnsGrid = Add-JebGrid $tabDns 12 146 604 176 @("Loại","Tên","Nội dung","TTL (s)","Chế độ")
$dnsGrid.Columns[0].FillWeight=61
$dnsGrid.Columns[2].FillWeight=206
$dnsGrid.Columns[3].FillWeight=65
$dnsGrid.Columns[4].FillWeight=78
$dnsGrid.RowTemplate.Height=26
$dnsGrid.CellBorderStyle="SingleHorizontal"
$dnsGrid.GridColor=[Drawing.Color]::FromArgb(223,229,237)
$dnsGrid.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(245,248,252)
$dnsGrid.DefaultCellStyle.SelectionBackColor=[Drawing.Color]::FromArgb(0,104,215)
$dnsTitle=Add-Label $tabDns "Thêm bản ghi" 12 330 600 $true 22
$script:dnsType=Add-JebCombo $tabDns "Loại" 12 356 88 $dnsTypes
$script:dnsName=Add-JebText $tabDns "Tên (@ là gốc)" 110 356 128 "@"
$script:dnsValue=Add-JebText $tabDns "Nội dung" 248 356 270
$script:dnsTtl=Add-JebText $tabDns "TTL (giây)" 528 356 88 "3600"
$dnsPriority=Add-JebText $tabDns "Ưu tiên" 12 406 80 "10"
$dnsWeight=Add-JebText $tabDns "Trọng số" 102 406 80 "5"
$dnsPort=Add-JebText $tabDns "Cổng" 192 406 80 "443"
$btnDnsAdd=Add-Button $tabDns "Thêm" 284 421 106 31
$dnsCancel=Add-Button $tabDns "Đặt lại" 398 421 80 31
$btnDnsPreset=Add-Button $tabDns "Web + FTP + Mail" 486 421 130 31
$dnsHint=Add-JebHint $tabDns "" 12 458 604 36

function Get-JebDnsParams {
    $p=@{}
    if ($dnsServer.Text.Trim()) { $p.ComputerName=$dnsServer.Text.Trim() }
    return $p
}
function Get-JebDnsData($r) {
    $d=$r.RecordData
    switch ([string]$r.RecordType) {
        'A' { [string]$d.IPv4Address }
        'AAAA' { [string]$d.IPv6Address }
        'CNAME' { [string]$d.HostNameAlias }
        'MX' { [string]$d.MailExchange }
        'NS' { [string]$d.NameServer }
        'PTR' { [string]$d.PtrDomainName }
        'SRV' { [string]$d.DomainName }
        'TXT' { $d.DescriptiveText -join '' }
        default { [string]$d }
    }
}
function ConvertTo-JebDnsInput([string]$type,[string]$name,[string]$value,[string]$ttl) {
    if ($type -notin @('A','AAAA','CNAME','TXT','MX','NS','PTR','SRV')) { throw 'Loại bản ghi chưa hỗ trợ.' }
    if (!$name){throw 'Nhập tên hoặc @.'}
    if ($name -ne '@' -and ($name.Length -gt 253 -or $name -notmatch '^(\*|[\w-]{1,63})(\.[\w-]{1,63})*$')) {throw 'Tên không hợp lệ. Dùng @ cho tên miền gốc.'}
    if ($ttl -notmatch '^\d{1,10}$' -or [long]$ttl -lt 1 -or [long]$ttl -gt 2147483647) { throw 'TTL phải từ 1 đến 2147483647 giây.' }
    if ([string]::IsNullOrWhiteSpace($value)) {throw 'Chưa nhập nội dung.'}
    if ($type -ne 'TXT') { $value=$value.Trim() }
    if ($type -in 'A','AAAA') {
        $ip=$null
        $family=if($type -eq 'A'){'InterNetwork'}else{'InterNetworkV6'}
        if (($type -eq 'A' -and $value -notmatch '^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$') -or
            ![Net.IPAddress]::TryParse($value,[ref]$ip) -or $ip.AddressFamily -ne $family -or $value.Contains('%')) {throw "IP không hợp lệ cho $type."}
        $value=$ip.ToString()
    } elseif ($type -eq 'TXT') {
        if ([Text.Encoding]::UTF8.GetByteCount($value) -gt 255) {throw 'Chỉ hỗ trợ chỉnh một chuỗi TXT tối đa 255 byte.'}
    } else {
        if ($value -match '[/\\:@\s]' -or [uri]::CheckHostName($value) -ne 'Dns') {throw 'Nhập tên máy đích đầy đủ, ví dụ mail.example.com.'}
        $value=$value.TrimEnd('.')+'.'
    }
    @{Name=$name; Type=$type; Value=$value; Ttl=[TimeSpan]::FromSeconds([int]$ttl)}
}
function Reset-JebDnsEditor {
    $script:editingRecord=$null
    $dnsName.Enabled=$dnsType.Enabled=$btnDnsPreset.Enabled=$true
    $dnsTitle.Text="Thêm bản ghi"
    $btnDnsAdd.Text="Thêm"
    $dnsValue.Clear()
    $dnsName.Text="@"
    $dnsTtl.Text="3600"
}
function Update-JebDnsHint {
    $dnsPriority.Enabled=$dnsType.Text -in 'MX','SRV'
    $dnsWeight.Enabled=$dnsPort.Enabled=$dnsType.Text -eq 'SRV'
    $dnsHint.Text=switch($dnsType.Text){
        'A' {'IPv4 của máy đích. Mẫu nhanh tạo ba bản ghi A cho web, ftp và mail.'}
        'AAAA' {'Địa chỉ IPv6 của máy đích.'}
        'TXT' {'Nhập văn bản gốc, không thêm dấu ngoặc kép bao ngoài.'}
        'SRV' {'Ví dụ _sip._tcp → sip.example.com. Điền ưu tiên, trọng số và cổng.'}
        'MX' {'Máy nhận thư, ví dụ mail.example.com. Số ưu tiên nhỏ hơn được chọn trước.'}
        default {'Nhập tên máy đích đầy đủ. Các bản ghi chỉ phân giải DNS nội bộ.'}
    }
}
function Show-JebDnsRows {
    $dnsGrid.SuspendLayout()
    try {
        $dnsGrid.Rows.Clear()
        $q=$dnsQuery.Text.Trim()
        foreach ($item in $script:dnsCache) {
            if ($dnsFilter.SelectedIndex -gt 0 -and $item.Type -ne $dnsFilter.Text) {continue}
            if ($q -and "$($item.Name) $($item.Content)".IndexOf($q,[StringComparison]::OrdinalIgnoreCase) -lt 0) {continue}
            $index=$dnsGrid.Rows.Add([object[]]@($item.Type,$item.Name,$item.Content,$item.Seconds,"Chỉ DNS"))
            $dnsGrid.Rows[$index].Tag=$item
        }
        $dnsGrid.ClearSelection()
        $dnsCount.Text="$($dnsGrid.Rows.Count) / $($script:dnsCache.Count) bản ghi"
    } finally {$dnsGrid.ResumeLayout()}
}
function Update-JebDnsRecords {
    Reset-JebDnsEditor
    $script:dnsCache=@()
    Show-JebDnsRows
    if (-not (Test-JebModule "DnsServer" "DNS Server")) {return}
    $zone=$dnsZone.Text.Trim()
    if (!$zone) {throw 'Chọn vùng DNS trước.'}
    $p=Get-JebDnsParams
    $script:dnsCache=@(foreach ($r in (Get-DnsServerResourceRecord -ZoneName $zone @p -ErrorAction Stop | Sort-Object RecordType,HostName)) {
        $data=Get-JebDnsData $r
        $d=$r.RecordData
        $content=switch ([string]$r.RecordType) {
            'MX' {"$($d.Preference) $data"}
            'SRV' {"$($d.Priority) $($d.Weight) $($d.Port) $data"}
            default {$data}
        }
        [pscustomobject]@{Raw=$r;Zone=$zone;Server=$dnsServer.Text.Trim();Name=$r.HostName;Type=[string]$r.RecordType;Content=$content;Value=$data;Seconds=[int]$r.TimeToLive.TotalSeconds}
    })
    Show-JebDnsRows
}
function Get-JebSelectedRecord {
    if ($dnsGrid.SelectedRows.Count -ne 1) {throw 'Chọn một dòng trong bảng.'}
    $item=$dnsGrid.SelectedRows[0].Tag
    if ($item.Type -notin $dnsTypes) {throw 'Loại này chỉ hỗ trợ xem.'}
    if ($item.Zone -ne $dnsZone.Text.Trim() -or $item.Server -ne $dnsServer.Text.Trim()) {throw 'Máy chủ hoặc vùng đã thay đổi. Hãy tải lại.'}
    return $item
}

$dnsQuery.Add_TextChanged({Show-JebDnsRows})
$dnsFilter.Add_SelectedIndexChanged({Show-JebDnsRows})
$dnsType.Add_SelectedIndexChanged({Update-JebDnsHint})
Update-JebDnsHint
$dnsCancel.Add_Click({Reset-JebDnsEditor})
$invalidateDns={
    Reset-JebDnsEditor
    $script:dnsCache=@()
    Show-JebDnsRows
}
$dnsServer.Add_TextChanged($invalidateDns)
$dnsZone.Add_TextChanged($invalidateDns)
$dnsZone.Add_SelectedIndexChanged({if (!$script:fillingZones -and $dnsZone.SelectedIndex -ge 0){Invoke-JebRead 'Tải bản ghi' {Update-JebDnsRecords}}})
$dnsRefresh.Add_Click({Invoke-JebRead 'Tải bản ghi' {Update-JebDnsRecords}})
$btnDnsZones.Add_Click({
    Invoke-JebRead 'Tải vùng DNS' {
        if (-not (Test-JebModule 'DnsServer' 'DNS Server')) {return}
        $p=Get-JebDnsParams
        $zones=@(Get-DnsServerZone @p -ErrorAction Stop | Where-Object {!$_.IsAutoCreated} | Select-Object -ExpandProperty ZoneName)
        $current=$dnsZone.Text
        $dnsZone.Items.Clear()
        $dnsZone.Text=''
        foreach ($z in $zones) {[void]$dnsZone.Items.Add($z)}
        if (!$zones.Count) {throw 'Máy chủ chưa có vùng DNS.'}
        $script:fillingZones=$true
        try {$dnsZone.SelectedItem=if($current -in $zones){$current}else{$zones[0]}}
        finally {$script:fillingZones=$false}
        Update-JebDnsRecords
    }
})
$dnsEdit.Add_Click({
    Invoke-JebRead 'Sửa bản ghi' {
        $item=Get-JebSelectedRecord
        $d=$item.Raw.RecordData
        if ($item.Type -eq 'TXT' -and @($d.DescriptiveText).Count -gt 1){throw 'Dùng DNS Manager để sửa TXT gồm nhiều chuỗi.'}
        $script:editingRecord=$item
        $dnsName.Enabled=$dnsType.Enabled=$btnDnsPreset.Enabled=$false
        $dnsType.Text=$item.Type
        $dnsName.Text=$item.Name
        $dnsValue.Text=$item.Value
        $dnsTtl.Text=$item.Seconds
        if ($item.Type -eq 'MX') {$dnsPriority.Text=$d.Preference}
        if ($item.Type -eq 'SRV') {$dnsPriority.Text=$d.Priority; $dnsPort.Text=$d.Port; $dnsWeight.Text=$d.Weight}
        $dnsTitle.Text="Đang sửa $($item.Type)  $($item.Name)  •  $($item.Zone)"
        $btnDnsAdd.Text='Lưu sửa'
        $dnsValue.Focus()
    }
})
$dnsGrid.Add_CellDoubleClick({param($s,$e) if ($e.RowIndex -ge 0){$dnsEdit.PerformClick()}})
$btnDnsAdd.Add_Click({
    Invoke-JebRead 'Kiểm tra DNS' {
        $zone=$dnsZone.Text.Trim()
        if (!$zone) {throw 'Chưa chọn vùng DNS.'}
        $entry=ConvertTo-JebDnsInput $dnsType.Text $dnsName.Text.Trim() $dnsValue.Text $dnsTtl.Text.Trim()
        $data=$entry.Value
        $fields=switch($entry.Type) {
            'A' {@{IPv4Address=[ipaddress]$data}}
            'AAAA' {@{IPv6Address=[ipaddress]$data}}
            'CNAME' {@{HostNameAlias=$data}}
            'TXT' {@{DescriptiveText=$data}}
            'NS' {@{NameServer=$data}}
            'PTR' {@{PtrDomainName=$data}}
            'MX' {@{MailExchange=$data;Preference=[uint16]$dnsPriority.Text}}
            'SRV' {@{DomainName=$data;Priority=[uint16]$dnsPriority.Text;Port=[uint16]$dnsPort.Text;Weight=[uint16]$dnsWeight.Text}}
        }
        $old=$script:editingRecord
        $verb=if($old){'Sửa'}else{'Thêm'}
        Invoke-JebAction "$verb $($entry.Type) $($entry.Name) trong $zone, TTL $($entry.Ttl.TotalSeconds) giây" {
            if (!(Test-JebModule 'DnsServer' 'DNS Server')) {return}
            $p=Get-JebDnsParams
            if ($old) {
                if ($old.Zone -ne $zone -or $old.Server -ne $dnsServer.Text.Trim()){throw 'Cần tải lại vùng.'}
                $new=$old.Raw.Clone()
                $new.TimeToLive=$entry.Ttl
                foreach ($key in $fields.Keys) {
                    if ($key -eq 'DescriptiveText') {$new.RecordData.DescriptiveText=[string[]]@($data)}
                    else {$new.RecordData.$key=$fields[$key]}
                }
                Set-DnsServerResourceRecord -ZoneName $zone -OldInputObject $old.Raw -NewInputObject $new @p -ErrorAction Stop
            } else {
                $fields[$entry.Type]=$true
                Add-DnsServerResourceRecord -ZoneName $zone -Name $entry.Name -TimeToLive $entry.Ttl @fields @p -ErrorAction Stop
            }
            Write-Log "$verb $($entry.Type) $($entry.Name) trong $zone thành công." 'Green'
            Update-JebDnsRecords
        }
    }
})
$btnDnsDelete.Add_Click({
    Invoke-JebRead 'Chọn bản ghi' {
        $item=Get-JebSelectedRecord
        Invoke-JebAction "Xóa một bản ghi $($item.Type) $($item.Name) trong $($item.Zone)" {
            if (!(Confirm-Msg "Xóa đúng dòng $($item.Type) $($item.Name) → $($item.Content) trong $($item.Zone)?" 'Xác nhận xóa' 'Warning')) {return}
            $p=Get-JebDnsParams
            Remove-DnsServerResourceRecord -ZoneName $item.Zone -InputObject $item.Raw -Force @p -ErrorAction Stop
            Update-JebDnsRecords
        }
    }
})
