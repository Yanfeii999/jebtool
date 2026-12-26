# Jebtool 1.1.11 cho Windows x64

[Tải Jebtool-v1.1.11.exe](Jebtool-Release/Jebtool-v1.1.11.exe) và bấm đúp để mở. Đây là một file phát hành có sẵn .NET 8 Desktop, giao diện WPF và công cụ quản trị Rust. Bản này chưa ký Authenticode. [Đối chiếu SHA-256](Jebtool-Release/Jebtool-v1.1.11.exe.sha256) nếu cần.

## Nếu Chrome báo “Chưa xác minh”

Khi thông báo ghi rõ Duyệt web an toàn đang tắt, mở **Cài đặt → Quyền riêng tư và bảo mật → Bảo mật → Duyệt web an toàn**. Chọn **Bảo vệ tiêu chuẩn** rồi thử tải lại. Nếu Chrome vẫn cảnh báo tệp nguy hiểm, dừng lại và kiểm tra cảnh báo trước khi mở. Xem [giải thích của Google](https://support.google.com/chrome/answer/6261569?hl=vi) và [cách chọn mức bảo vệ](https://support.google.com/chrome/answer/9890866?hl=vi).

Mã SHA-256 dùng để đối chiếu nội dung tệp với bản phát hành. Tệp chưa có chữ ký số của nhà phát hành.


## Sử dụng

Trong AI & MCP, nút **+** đưa nội dung DOCX, TXT, LOG, MD, CSV, JSON, XML hoặc YAML vào ô soạn. Giới hạn 8 MB và 8.000 ký tự cả câu hỏi. Kiểm tra thông tin riêng tư trước khi gửi. Chọn model ở bên phải ô nhập. Enter để gửi, Shift+Enter để xuống dòng.

- **Trang chủ** hiển thị CPU, RAM và thời gian hoạt động. Bấm **Làm mới** để lấy mẫu mới. Bấm đúp EXE mở trực tiếp phần quản trị WinForms với khóa bản quyền như bản trước. Trong AI & MCP, dấu **+** cho chọn mọi tệp. Jebtool đọc văn bản UTF-8, DOCX và nhận dạng chữ trong ảnh bằng Windows OCR. Các chức năng này dùng Windows PowerShell 5.1 theo chính sách máy. Ứng dụng tự quản lý thành phần chạy cục bộ dưới `%LOCALAPPDATA%\Jebtool`.
- **Kết nối** nhận IP hoặc tên máy và cổng. Đăng nhập qua hộp thoại Windows trên máy đích cho phép RDP. Windows Home dùng làm máy xem. Dùng **Mở lời mời** nếu muốn chia sẻ phiên có người xác nhận và hai máy có Windows Remote Assistance. Chưa có relay theo ID hay dịch vụ điều khiển ngầm.
- **Trợ lý AI** → **Cài đặt AI** để lưu khóa OpenAI, Gemini hoặc Claude. Dán ảnh bằng Ctrl+V hoặc chọn PNG/JPEG. Windows OCR chuyển ảnh thành chữ trên máy. Đọc lại, xóa thông tin riêng và bấm **Gửi**. Chỉ văn bản được gửi tới model. Khi thiếu OCR hoặc gói ngôn ngữ Windows, nhập nội dung lỗi bằng tay. Mô hình YOLO không được kèm trong bản này.
- AI lọc câu hỏi theo Windows Server, quản trị mạng, CCNA và MCSA. Bộ lọc từ khóa có thể phân loại nhầm. Ứng dụng chỉ tra các trang Microsoft Learn và RFC đã chọn trong `modules/topics.json`. Mỗi cuộc trò chuyện có một nhà cung cấp. Khóa và lịch sử lưu theo tài khoản Windows bằng DPAPI. Ứng dụng gửi tối đa 20 lượt gần nhất khi hỏi.
- **MCP** có nút kiểm tra và sửa. Có thể bật quyền gọi công cụ AI trong phiên hiện tại. Một tin nhắn có thể yêu cầu kiểm tra cục bộ hoặc lưu hồ sơ RDP tạm quá 24 giờ thành .bak rồi kiểm tra lại. Kết quả nêu số hồ sơ trước và sau. Không chạy lệnh tùy ý do AI sinh ra. Máy chủ stdio còn cung cấp `system_status` cho agent bên ngoài.
- **VI / EN** và sáng / tối áp dụng cho phần WPF. Các cửa sổ quản trị cũ vẫn dùng tiếng Việt. Cần Windows có Desktop Experience. Chưa xác minh mọi phiên bản Windows Server.

## Dành cho người phát triển

Cài .NET SDK 8 trở lên, Rust MSVC và Windows SDK. Chạy `scripts/build.ps1` để build cả Rust và WPF thành một file `artifacts/Jebtool/Jebtool.exe`. Để kiểm thử, dùng `dotnet run --project tests/RemoteApp.Checks -c Release -p:BundleManager=true -- --ui --web`, `tests/RemoteApp.ps1 -Window -Manager` và `tests/Smoke.ps1`. Kiểm thử web dùng tài liệu công khai. Kiểm thử cửa sổ quản trị dừng ở bước nhập bản quyền.

Nếu có mô hình nhận diện hộp thoại lỗi được cấp phép, đặt tại `src/RemoteApp.Client/Models/error-dialogs.onnx` trước khi build. Bộ đọc Windows ML nhận YOLOv8 một lớp, NCHW 640×640, đầu ra 1×5×N trước NMS. Khi thiếu mô hình hoặc không tìm thấy vùng phù hợp, OCR đọc toàn ảnh.

## Thành phần quản trị Windows Server

Ứng dụng dùng Windows PowerShell 5.1, WinForms và .NET Framework sẵn có trên Windows có giao diện Desktop. Rust đóng gói giao diện cùng các module vào một EXE và cung cấp MCP cục bộ. Khi chạy, ứng dụng tạo một bản script UTF-8 có thể đọc được trong `%LOCALAPPDATA%\Jebtool\Runtime`, đối chiếu nội dung, mở bằng PowerShell theo chính sách của Windows và dọn tệp khi kết thúc bình thường. Các thao tác quản trị cần quyền tương ứng.

### Các chức năng quản trị

- **DNS** — Cài công cụ quản trị DNS (RSAT) trên máy chạy Jebtool. Chọn máy chủ, tải vùng và lọc theo loại hoặc nội dung. Bấm đúp một dòng để sửa dữ liệu và TTL. Tên và loại được khóa khi sửa. Bản ghi TXT nhiều chuỗi chỉ xem trong trình sửa. Bảng quản lý Windows DNS nội bộ.
- **Giám sát** — Đo máy này để xem bộ đếm Windows. Quét ngay để kiểm tra thêm các đích và cổng đã nhập. Bảng phân biệt dung lượng đĩa với thời gian đĩa bận. Đối chiếu Page Faults với Pages/sec trước khi kết luận thiếu RAM.
- **Zabbix** — Cần Zabbix 7.x, agent đang chạy và có thể liên lạc trên cổng 10050. Điền URL HTTPS của frontend, token API có quyền tương ứng, tên nhóm và template đã có. Dùng tên máy mà Zabbix phân giải được hoặc IPv4. Tự cấu hình tạo host hoặc bổ sung liên kết thiếu. Chọn lấy sự cố để đọc Problems. Nếu có lỗi giữa chừng, kiểm tra các host đã tạo trước khi chạy lại.
- **Thư tự động** — Trong Giám sát, nhập máy chủ SMTP hỗ trợ STARTTLS, người gửi, người nhận và tài khoản nếu cần. Thử gửi thư. Bật thông báo, lưu cấu hình, tắt Chạy thử khi sẵn sàng và bật Tự quét. Jebtool gửi theo thay đổi trạng thái khi ứng dụng còn mở. Phiên mới sẽ thông báo lại sự cố đang xảy ra. Cảnh báo khi máy mất điện cần Zabbix và kênh thông báo chạy trên máy khác.
- **AI & MCP** — Chọn nhà cung cấp, nhập khóa riêng, tải danh sách model, chọn model chat và lưu. Enter gửi, Shift+Enter xuống dòng. Chỉ bật đính kèm số liệu khi muốn gửi thông tin giám sát tới nhà cung cấp. Trong MCP, chọn Agent rồi sao chép cấu hình. Trong cấu hình agent, đường dẫn trỏ tới EXE hiện tại. Với bên thứ ba, xem lại lệnh và quyền truy cập trước khi kết nối.
- **VPN & Remote** — Hai bên dùng Quick Assist để hỗ trợ bằng mã và xác nhận chia sẻ. Windows Remote Assistance có thể dùng khi máy hỗ trợ. Remote Desktop mở giao diện đăng nhập chuẩn của Windows. Các tiện ích này phụ thuộc phiên bản và cấu hình Windows.

Cấu hình mới bảo vệ khóa AI, cấu hình MCP và thông tin đăng nhập giám sát bằng DPAPI của tài khoản Windows. Nếu từng dùng mcp.json cũ, ứng dụng chỉ nhập khi chưa có bản DPAPI và giữ nguyên tệp cũ. Kiểm tra thông tin riêng tư trong tệp đó.

### Kiểm thử riêng thành phần Rust và WinForms

Dùng Rust stable MSVC, Visual Studio Build Tools và Windows SDK x64 có rc.exe trong PATH. Chạy tại gốc repo.

```powershell
cargo test --locked --manifest-path native/Cargo.toml
cargo build --locked --release --manifest-path native/Cargo.toml
powershell.exe -NoProfile -STA -File tests/Smoke.ps1
```

Kết quả ở `native/target/release/jebtool.exe`. Quy trình này dùng mã nguồn hiện tại, độc lập với các file đóng gói cũ. Kiểm thử WinForms dùng DNS và Zabbix giả lập, các API HTTP trên loopback, MCP qua EXE và bộ đếm thật của máy chạy. Cần kiểm tra riêng với dịch vụ đã triển khai.

Tài liệu Microsoft về [SmartScreen](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation) và [chính sách PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies).
