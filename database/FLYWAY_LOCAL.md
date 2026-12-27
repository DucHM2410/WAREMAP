# WareMap · Cài PostgreSQL local và chạy Flyway

Lâm, Hùng và Đức làm các bước dưới đây trên máy của mình. Cả ba có thể dùng cùng tên database `waremap_local` và cùng tên tài khoản `waremap_local_owner` vì mỗi máy có một PostgreSQL riêng. Flyway đọc các file migration trong repo và ghi lại phiên bản đã chạy. Mật khẩu do mỗi người tự đặt.

## 1. Chuẩn bị trên Windows

1. Cài **PostgreSQL 18** bằng bộ cài cho Windows. Chọn PostgreSQL Server và Command Line Tools. Ghi nhớ mật khẩu của tài khoản quản trị `postgres` và cổng đã chọn, thường là `5432`.
2. Cài **JDK 17 trở lên** và **Apache Maven 3.9.x**. Flyway chạy qua Maven của repo và Maven tải plugin ở lần đầu.
3. Mở PowerShell ở thư mục gốc `WAREMAP`, nơi có `package.json` và thư mục `database`. Kéo phiên bản code có file `database/pom.xml` về máy trước khi chạy. [PostgreSQL cho Windows](https://www.postgresql.org/download/windows/), [Cài Maven](https://maven.apache.org/install.html), [Flyway Maven](https://documentation.red-gate.com/flyway/reference/usage/maven-goal)

Kiểm tra công cụ và kết nối. Nếu PowerShell chưa nhận `psql`, dòng đầu thêm công cụ PostgreSQL vào PATH của cửa sổ hiện tại. Đổi đường dẫn nếu PostgreSQL được cài ở chỗ khác.

```powershell
$env:Path = 'C:\Program Files\PostgreSQL\18\bin;' + $env:Path
$waremapPort = 5432
psql --version
mvn -v
pg_isready -h 127.0.0.1 -p $waremapPort
```

`mvn -v` cần hiển thị Maven và Java. `pg_isready` cần báo `accepting connections`. Nếu lúc cài chọn cổng khác, sửa `$waremapPort` trước khi chạy phần dưới.

## 2. Tạo tài khoản và database local

Chạy hai lệnh dưới **một lần trên mỗi máy**. Lệnh đầu sẽ hỏi mật khẩu mới cho tài khoản `waremap_local_owner`. Nếu công cụ hỏi mật khẩu kết nối của `postgres`, dùng mật khẩu đã đặt khi cài PostgreSQL. Lệnh thứ hai tạo database và giao quyền sở hữu cho tài khoản vừa tạo.

```powershell
createuser -h 127.0.0.1 -p $waremapPort -U postgres --no-superuser --no-createdb --no-createrole --pwprompt waremap_local_owner
createdb -h 127.0.0.1 -p $waremapPort -U postgres -O waremap_local_owner waremap_local
```

Nếu role hoặc database đã tồn tại từ lần làm trước, dùng lại thông tin đăng nhập đúng. Nếu database đó đã chạy bộ **10 migration cũ** hoặc đã được khởi tạo bằng SQL thủ công, dùng một database local mới và thay tên tương ứng trong các lệnh bên dưới. Cách này giữ dữ liệu thử cũ.

## 3. Chạy chín migration

Trong cùng cửa sổ PowerShell, đặt thông tin kết nối. Khi được hỏi, nhập mật khẩu của `waremap_local_owner`. Mật khẩu được truyền qua biến môi trường của phiên hiện tại.

```powershell
$env:FLYWAY_URL = "jdbc:postgresql://127.0.0.1:${waremapPort}/waremap_local"
$env:FLYWAY_USER = 'waremap_local_owner'
$waremapCredential = [pscredential]::new(
    $env:FLYWAY_USER,
    (Read-Host 'Nhap mat khau waremap_local_owner' -AsSecureString)
)
$env:FLYWAY_PASSWORD = $waremapCredential.GetNetworkCredential().Password
Remove-Variable waremapCredential

mvn -f database/pom.xml flyway:info
mvn -f database/pom.xml flyway:migrate
mvn -f database/pom.xml flyway:validate flyway:info
```

Ở lần đầu, `info` liệt kê chín migration chờ chạy. `migrate` áp dụng theo thứ tự dưới đây và báo `BUILD SUCCESS`. Sau đó `validate` kiểm tra lại file với lịch sử trong database và `info` hiển thị chín dòng `Success`.

| Phiên bản | Tạo phần nào |
| --- | --- |
| V001 | Tài khoản, phân quyền, kho, kệ, ô, SKU, lô và tồn đầu kỳ. |
| V002 | QR, thùng, kiểm nhận, sức chứa, cất hàng, xuất hàng và kiểm kê. |
| V003 | Chuyển kho, xử lý chênh lệch, thông báo và các ràng buộc toàn vẹn. |
| V004 | Xác thực tài khoản và đọc quyền theo kho. |
| V005 | Quản lý nhân viên. Sau khi nâng cấp, chạy lại `database/grant_backend.sql` theo README. |
| V006 | Xét duyệt đăng ký và cấp gói. Chạy lại `database/grant_backend.sql` sau khi nâng cấp. |
| V007 | Ngành hàng và nhật ký quản trị. Chạy lại `database/grant_backend.sql` sau khi nâng cấp. |
| V008 | Nhà cung cấp và phiếu nhập nháp. Chạy lại `database/grant_backend.sql` sau khi nâng cấp. |
| V009 | Tra cứu và hủy phiếu nhập. Chạy lại `database/grant_backend.sql` sau khi nâng cấp. |

Khi chạy lại `flyway:migrate` mà repo chưa có migration mới, Flyway sẽ báo schema đã cập nhật. [Tài liệu Flyway về migrate và validate](https://documentation.red-gate.com/flyway/reference/usage/maven-goal)

## 4. Xác nhận database đã sẵn sàng

Mở `psql` và nhập lại mật khẩu của `waremap_local_owner` khi được hỏi. Nếu nhóm dùng pgAdmin, có thể chạy hai câu SQL dưới trong Query Tool của database `waremap_local`.

```powershell
psql -h 127.0.0.1 -p $waremapPort -U waremap_local_owner -d waremap_local
```

```sql
SELECT version, description, success
FROM public.flyway_schema_history
WHERE version IS NOT NULL
ORDER BY installed_rank;

SELECT count(*) AS waremap_tables
FROM pg_tables
WHERE schemaname = 'waremap';
```

Kết quả cần thấy là **9 dòng phiên bản**, tất cả có `success = t`, và **37 bảng nghiệp vụ**. Bảng lịch sử Flyway nằm trong schema `public`. Database mới có cấu trúc và hàm nghiệp vụ, hàng hóa mẫu do nhóm nạp theo bài kiểm thử. Gõ `\q` để thoát `psql`.

Sau khi làm xong có thể xóa biến kết nối khỏi PowerShell bằng `Remove-Item Env:FLYWAY_URL, Env:FLYWAY_USER, Env:FLYWAY_PASSWORD`. Lần sau mở PowerShell mới, đặt lại `$waremapPort` và các biến ở bước 3.

## 5. Khi có thay đổi từ thành viên khác

Kéo code mới về, đặt thông tin kết nối rồi chạy `flyway:migrate` và `flyway:validate` bằng cùng lệnh Maven ở trên. Nếu cần thay đổi cấu trúc, tạo file phiên bản kế tiếp như `V010__them_chuc_nang.sql`. Sau khi migration đã dùng chung, giữ nguyên các file đã áp dụng để lịch sử trên ba máy khớp nhau. [Flyway versioned migrations](https://documentation.red-gate.com/flyway/flyway-concepts/migrations/versioned-migrations)

| Khi gặp lỗi | Kiểm tra |
| --- | --- |
| PowerShell báo không tìm thấy `psql` hoặc `mvn` | Kiểm tra thư mục cài, PATH và mở lại PowerShell khi vừa sửa biến hệ thống. |
| `Connection refused` | Mở `services.msc` xem dịch vụ PostgreSQL đã chạy chưa. Kiểm tra lại cổng bằng `pg_isready`. |
| `password authentication failed` | Kiểm tra đang dùng mật khẩu của `waremap_local_owner` cho Flyway. |
| `relation already exists` hoặc sai checksum | Kiểm tra tên database và lịch sử migration. Nếu đang dùng DB thử từ bộ 10 file cũ, tạo một DB local mới cho bộ chín migration. |
