# WareMap

| Thư mục | Nội dung |
| --- | --- |
| [frontend/](frontend/) | Ứng dụng React, Vite và Tailwind. GitHub Pages xuất bản build từ thư mục này. |
| [backend/](backend/) | REST backend khởi tạo từ Spring Initializr với Spring Boot 4.2.1, JDK 25 và Maven. |
| [database/](database/) | Migration PostgreSQL, cấu hình Flyway và bộ kiểm thử nghiệp vụ SQL. |

## 1. Chuẩn bị PostgreSQL

Làm theo [hướng dẫn Flyway local](database/FLYWAY_LOCAL.md) để tạo `waremap_local` và chạy ba migration. Sau đó, dùng tài khoản quản trị PostgreSQL để tạo login `waremap_backend` và dùng tài khoản sở hữu schema để cấp quyền theo script trong repo. Chạy các lệnh dưới đây ở thư mục gốc WareMap:

```powershell
$pgPort = 5432
createuser -h 127.0.0.1 -p $pgPort -U postgres --no-superuser --no-createdb --no-createrole --pwprompt waremap_backend
psql -X -h 127.0.0.1 -p $pgPort -U waremap_local_owner -d waremap_local -v backend_role=waremap_backend -f database/grant_backend.sql
```

Thay cổng và tài khoản quản trị theo cụm của bạn. Lệnh `createuser` chỉ cần chạy khi chưa có login. Mỗi người dùng mật khẩu riêng. Trên máy Lâm, cụm WareMap đã được cấu hình ở cổng `55483` và đã có login backend. Thông tin đăng nhập runtime được lưu mã hóa trong `%LOCALAPPDATA%\WareMap\PostgreSQL18\backend.credential.xml`.

## 2. Chạy backend

Cần JDK 25. Từ thư mục gốc repo, đặt thông tin kết nối rồi chạy Maven Wrapper:

```powershell
$pgPort = 5432
$env:WAREMAP_DB_URL = "jdbc:postgresql://127.0.0.1:${pgPort}/waremap_local"
$env:WAREMAP_DB_USER = 'waremap_backend'
$dbCredential = [pscredential]::new($env:WAREMAP_DB_USER, (Read-Host 'Mat khau waremap_backend' -AsSecureString))
$env:WAREMAP_DB_PASSWORD = $dbCredential.GetNetworkCredential().Password
Remove-Variable dbCredential

Set-Location backend
.\mvnw.cmd spring-boot:run
```

Trên máy Lâm, đặt `$pgPort = 55483` và có thể thay dòng tạo `$dbCredential` bằng `$dbCredential = Import-Clixml "$env:LOCALAPPDATA\WareMap\PostgreSQL18\backend.credential.xml"`. Với Maven đã cài, từ gốc repo có thể dùng `mvn -f backend/pom.xml spring-boot:run`.

Mở một PowerShell khác và kiểm tra:

```powershell
$health = Invoke-RestMethod 'http://127.0.0.1:8080/actuator/health'
$health.status
$health.components.db.status
```

Cả hai kết quả cần là `UP`. Flyway chạy riêng từ `database/pom.xml`. Backend hiện cung cấp endpoint kiểm tra sức khỏe, còn đăng nhập và API nghiệp vụ sẽ được bổ sung khi triển khai. Khi dừng backend có thể xóa `Env:WAREMAP_DB_PASSWORD` khỏi phiên PowerShell.

## 3. Chạy frontend

Từ thư mục gốc repo, mở một PowerShell riêng. Nhóm dùng **Node.js 24.13.1** theo `.nvmrc`. GitHub Pages đọc phiên bản từ file này và Figma Make dùng cùng phiên bản trong `.mise.toml`. Nếu dùng nvm-windows, chọn phiên bản bằng `nvm use 24.13.1` sau khi đã cài. Trong Figma Make, preview được khởi động bằng script của môi trường đó.

```powershell
node --version
Set-Location frontend
npm ci
npm run dev
```

Vite mặc định chạy trên cổng `8443`. `npm test` chạy test frontend và `npm run build` tạo thư mục `frontend/dist/`. Frontend hiện dùng dữ liệu demo trên trình duyệt. Việc gọi API Spring Boot sẽ được thực hiện theo từng chức năng.
