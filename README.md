# Jebtool 1.1.0 cho Windows x64

Mở [Jebtool-v1.1.0.exe](Jebtool-Release/Jebtool-v1.1.0.exe) bằng cách bấm đúp và nhập key bản quyền. Bản thử nghiệm chưa có chữ ký Authenticode. [Mã SHA-256](Jebtool-Release/Jebtool-v1.1.0.exe.sha256) giúp đối chiếu bản tải về.

Ứng dụng dùng Windows PowerShell 5.1, WinForms và .NET Framework sẵn có trên Windows có giao diện Desktop. Rust đóng gói giao diện cùng các module vào một EXE và cung cấp MCP cục bộ. Khi chạy, ứng dụng tạo một bản script UTF-8 có thể đọc được trong `%LOCALAPPDATA%\Jebtool\Runtime`, đối chiếu nội dung, mở bằng PowerShell theo chính sách của Windows và dọn tệp khi kết thúc bình thường. Các thao tác quản trị cần quyền tương ứng.

## Dùng các chức năng mới

- **DNS** — Cài công cụ quản trị DNS (RSAT) trên máy chạy Jebtool. Chọn máy chủ, tải vùng và lọc theo loại hoặc nội dung. Bấm đúp một dòng để sửa dữ liệu và TTL. Tên và loại được khóa khi sửa. Bản ghi TXT nhiều chuỗi chỉ xem trong trình sửa. Bảng quản lý Windows DNS nội bộ.
- **Giám sát** — Đo máy này để xem bộ đếm Windows. Quét ngay để kiểm tra thêm các đích và cổng đã nhập. Bảng phân biệt dung lượng đĩa với thời gian đĩa bận. Đối chiếu Page Faults với Pages/sec trước khi kết luận thiếu RAM.
- **Zabbix** — Cần Zabbix 7.x, agent đang chạy và có thể liên lạc trên cổng 10050. Điền URL HTTPS của frontend, token API có quyền tương ứng, tên nhóm và template đã có. Dùng tên máy mà Zabbix phân giải được hoặc IPv4. Tự cấu hình tạo host hoặc bổ sung liên kết thiếu. Chọn lấy sự cố để đọc Problems. Nếu có lỗi giữa chừng, kiểm tra các host đã tạo trước khi chạy lại.
- **Thư tự động** — Trong Giám sát, nhập máy chủ SMTP hỗ trợ STARTTLS, người gửi, người nhận và tài khoản nếu cần. Thử gửi thư. Bật thông báo, lưu cấu hình, tắt Chạy thử khi sẵn sàng và bật Tự quét. Jebtool gửi theo thay đổi trạng thái khi ứng dụng còn mở. Phiên mới sẽ thông báo lại sự cố đang xảy ra. Cảnh báo khi máy mất điện cần Zabbix và kênh thông báo chạy trên máy khác.
- **AI & MCP** — Chọn nhà cung cấp, nhập khóa riêng, tải danh sách model, chọn model chat và lưu. Enter gửi, Shift+Enter xuống dòng. Chỉ bật đính kèm số liệu khi muốn gửi thông tin giám sát tới nhà cung cấp. Với MCP chọn jebtool, kết nối và gọi `system_status` với `{}` để đọc CPU, RAM và uptime. Trong cấu hình agent, đường dẫn trỏ tới EXE hiện tại. Với bên thứ ba, xem lại lệnh và quyền truy cập trước khi kết nối.
- **VPN & Remote** — Hai bên dùng Quick Assist để hỗ trợ bằng mã và xác nhận chia sẻ. Windows Remote Assistance có thể dùng khi máy hỗ trợ. Remote Desktop mở giao diện đăng nhập chuẩn của Windows. Các tiện ích này phụ thuộc phiên bản và cấu hình Windows.

Cấu hình mới bảo vệ khóa AI, cấu hình MCP và thông tin đăng nhập giám sát bằng DPAPI của tài khoản Windows. Nếu từng dùng mcp.json cũ, ứng dụng chỉ nhập khi chưa có bản DPAPI và giữ nguyên tệp cũ. Kiểm tra thông tin riêng tư trong tệp đó.

## Build từ mã nguồn

Dùng Rust stable MSVC, Visual Studio Build Tools và Windows SDK x64 có rc.exe trong PATH. Chạy tại gốc repo.

```powershell
cargo test --locked --manifest-path native/Cargo.toml
cargo build --locked --release --manifest-path native/Cargo.toml
powershell.exe -NoProfile -STA -File tests/Smoke.ps1
```

Kết quả ở `native/target/release/jebtool.exe`. Quy trình này dùng mã nguồn hiện tại, độc lập với các file đóng gói cũ. Kiểm thử WinForms dùng DNS và Zabbix giả lập, các API HTTP trên loopback, MCP qua EXE và bộ đếm thật của máy chạy. Cần kiểm tra riêng với dịch vụ đã triển khai.

Tài liệu Microsoft về [SmartScreen](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation) và [chính sách PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies).
