# WareMap

| Thư mục | Nội dung |
| --- | --- |
| [frontend/](frontend/) | Ứng dụng React, Vite và Tailwind. GitHub Pages xuất bản build từ thư mục này. |
| [backend/](backend/) | REST backend khởi tạo từ Spring Initializr với Spring Boot 4.2.1, JDK 25 và Maven. |
| [database/](database/) | Migration PostgreSQL, cấu hình Flyway và bộ kiểm thử nghiệp vụ SQL. |

## 1. Chuẩn bị PostgreSQL

Làm theo [hướng dẫn Flyway local](database/FLYWAY_LOCAL.md) để tạo `waremap_local` và chạy chín migration. Sau đó, dùng tài khoản quản trị PostgreSQL để tạo login `waremap_backend` và dùng tài khoản sở hữu schema để cấp quyền theo script trong repo. Chạy các lệnh dưới đây ở thư mục gốc WareMap:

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

Cả hai kết quả cần là `UP`. Flyway chạy riêng từ `database/pom.xml`. Khi dừng backend có thể xóa `Env:WAREMAP_DB_PASSWORD` khỏi phiên PowerShell.

## 3. Chạy frontend

Từ thư mục gốc repo, mở một PowerShell riêng. Nhóm dùng **Node.js 24.13.1** theo `.nvmrc`. GitHub Pages đọc phiên bản từ file này và Figma Make dùng cùng phiên bản trong `.mise.toml`. Nếu dùng nvm-windows, chọn phiên bản bằng `nvm use 24.13.1` sau khi đã cài. Trong Figma Make, preview được khởi động bằng script của môi trường đó.

```powershell
node --version
Set-Location frontend
npm ci
npm run dev
```

Vite mặc định chạy trên cổng `8443`. `npm test` chạy test frontend và `npm run build` tạo thư mục `frontend/dist/`. Form Đăng nhập mở danh sách quyền từ máy chủ. Các nút trải nghiệm demo mở dữ liệu mẫu trên trình duyệt.

## Tiếp nhận đăng ký (I1-01, FR-20)

1. Từ trang đăng nhập chọn **Yêu cầu cấp tài khoản**. Sau khi gửi, lưu liên kết tra cứu riêng để xem trạng thái và gửi bổ sung theo yêu cầu. Người giữ liên kết có thể gửi nội dung bổ sung.
2. Đăng nhập bằng tài khoản thật có bản ghi đang hoạt động trong `waremap.platform_admins`. Tài khoản này do người vận hành cấp riêng. Chọn **Xét duyệt** để yêu cầu bổ sung, từ chối kèm lý do hoặc cấp gói. Gói dùng thử kéo dài 7 ngày, gói Đơn lẻ và Chuỗi kéo dài một tháng từ lúc duyệt. Hạn mức nhân viên không tính Chủ doanh.
3. Khi duyệt, sao chép liên kết và chuyển riêng cho đúng email trong hồ sơ. Chưa cấu hình gửi email tự động. Với localhost hãy thử bằng cửa sổ ẩn danh trên cùng máy. Trong danh sách **Đã duyệt**, thao tác **Tạo lại liên kết** vô hiệu hóa liên kết cũ và giữ nguyên mã lời mời. Liên kết dùng một lần trong tối đa 72 giờ và hết hiệu lực khi gói hết hạn.
4. Người nhận đặt mật khẩu mới hoặc xác nhận mật khẩu hiện có rồi đăng nhập. Màn hình hiển thị doanh nghiệp, gói, hạn mức và ngày hết hạn. Kho được tạo riêng sau khi cấp doanh nghiệp.

Các lệnh POST dùng cookie phiên và CSRF như I1-02. `POST /api/v1/registrations` trả mã hồ sơ và token tra cứu. `POST /api/v1/registrations/status` và `POST /api/v1/registrations/supplement` nhận token trong JSON. Quản trị dùng `GET /api/v1/admin/registrations` và `POST /api/v1/admin/registrations/{id}/review` với phiên bản hồ sơ `revision`. Duyệt lặp trả lại ba mã đã cấp, giữ nguyên liên kết đang có. API nhận lời mời dùng chung với I1-02.

## Đăng nhập và quyền kho (I1-02)

Sau khi nâng cấp DB cũ lên V009, chạy lại lệnh cấp quyền ở mục 1. Tài khoản ứng dụng có email trong `waremap.users` và mã băm PBKDF2 của Spring Security trong `waremap_auth.credentials`.

Chủ doanh vào **Nhân viên** và chọn **Mời nhân viên** để gán vai trò theo kho. Sao chép liên kết vừa tạo và gửi riêng cho người nhận. Liên kết dùng một lần trong 72 giờ. Nếu mất liên kết, thu hồi lời mời rồi tạo lại. Nhân viên mới đặt mật khẩu từ 12 ký tự. Người đã có tài khoản xác nhận bằng mật khẩu hiện tại.

Gói đang hiệu lực giới hạn số thành viên, tính cả thành viên bị khóa và lời mời còn hạn. Khóa chỉ thu hồi quyền tại doanh nghiệp đang quản lý. Khi mất quyền ở doanh nghiệp cuối cùng, phiên đăng nhập hết hiệu lực nếu người dùng cũng không có quyền quản trị nền tảng.

- Trước mỗi lần đăng nhập hoặc đăng xuất, lấy `data` từ `GET /api/v1/auth/csrf`, gửi lại trong header `X-CSRF-TOKEN` và giữ cookie phiên của máy chủ.
- `POST /api/v1/auth/login` nhận form URL-encoded gồm `email` và `password`. `POST /api/v1/auth/logout` kết thúc phiên. Cả hai trả 204 khi thành công.
- `GET /api/v1/me` trả `userId`, `email`, `platformAdmin`, `managedOrganizations` và `warehouses`. Mỗi kho trong danh sách có quyền xem, kèm `orgId`, `warehouseId`, `orgName`, `warehouseName`, `roleCode`, `canWrite`, `canApprove`.
- `GET /api/v1/organizations/{orgId}/warehouses/{warehouseId}/permissions?action=APPROVE` kiểm tra quyền cụ thể. Hỗ trợ `VIEW` (mặc định), `WRITE`, `APPROVE`. Phiên hết hiệu lực trả 401, thiếu quyền trả 403. Khi ghi dữ liệu, lấy actor từ `@AuthenticationPrincipal WareMapUser` và kiểm tra lại quyền trong thao tác ghi.

Để chạy lại `WarehouseSessionTests` và `ReceivingTests`, dùng DB riêng tên `wm_test_…` đã chạy V001–V009, `grant_backend.sql` và [bộ nghiệm thu SQL](database/README.md#chạy-nghiệm-thu). Đặt ba biến `WAREMAP_DB_*` tại mục 2 trỏ tới DB thử với login backend. Trong phiên kiểm thử, đặt thêm `WAREMAP_TEST_ADMIN` và `WAREMAP_TEST_ADMIN_PASSWORD` cho tài khoản nạp fixture. Chạy `.\mvnw.cmd verify` trong `backend/`. Maven bỏ qua ca tích hợp khi thiếu `WAREMAP_TEST_ADMIN`.

## Ngành hàng và nhật ký quản trị (I1-03)

Chủ doanh đăng nhập, mở **Kho của tôi**, chọn ngành tại đúng doanh nghiệp và bấm **Xác nhận ngành hàng**. Khi đổi ngành, nhập lý do và xác nhận. Người dùng khác thấy ngành và danh mục gợi ý khi đăng nhập, quay lại cửa sổ hoặc bấm **Tải lại quyền**. Dữ liệu kho đã phát sinh được giữ nguyên.

- `GET /api/v1/me` trả thêm `organizationSettings` cho các doanh nghiệp còn quyền truy cập. Mỗi phần tử gồm `orgId`, `orgName`, `industryCode` và `revision`.
- `PUT /api/v1/organizations/{orgId}/industry` nhận `revision`, `industryCode` (`mom-baby` hoặc `cosmetics`) và `reason` khi đổi ngành. Gửi cookie và CSRF như I1-02. Thành công trả 204. Nếu phiên bản đã cũ và lựa chọn khác cấu hình hiện tại, tải lại sau lỗi 409.
- **Nhật ký quản trị** của Chủ doanh dùng `GET /api/v1/organizations/{orgId}/audit` để xem lịch sử cấp quyền và cấu hình trong doanh nghiệp. Quản trị WareMap tra lịch sử đăng ký qua `GET /api/v1/admin/audit`. Cả hai API hỗ trợ `page` và `size`.

## Lập phiếu nhập nhà cung cấp (I2-01)

Dùng cookie đăng nhập và chọn kho có `canWrite=true` từ `GET /api/v1/me`. Các đường dẫn dưới đây có tiền tố `/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving`. Mọi POST dùng JSON và header `X-CSRF-TOKEN` lấy sau khi đăng nhập.

| Phương thức | Đường dẫn | Kết quả |
| --- | --- | --- |
| GET | `/suppliers?q=...&page=1&size=20` | Tìm nhà cung cấp đang hoạt động theo mã hoặc tên. |
| POST | `/suppliers` | Tạo nhà cung cấp dùng chung trong doanh nghiệp với `{"code":"NCC01","name":"Nhà cung cấp thử"}`. Mã trùng trả 409. |
| GET | `/skus?q=...&page=1&size=20` | Tìm SKU đang hoạt động theo mã hoặc tên, kèm đơn vị cơ sở. |
| GET | `/skus/{skuId}/options` | Lấy danh sách lô, hạn dùng và quy cách đóng gói của SKU. |
| POST | `/receipts` | Lưu phiếu nháp và trả mã phiếu, các dòng và nhãn QR từng thùng. |
| GET | `/receipts?q=...&status=DRAFT&page=1&size=10` | Tìm theo mã phiếu, chứng từ hoặc nhà cung cấp. Có thể bỏ bộ lọc trạng thái hoặc chọn `DRAFT`, `PROCESSING`, `CLOSED`, `CANCELED`. |
| GET | `/receipts/{receiptId}` | Mở chi tiết tại kho nhận. Mã QR đã thu hồi trả về `null`. |
| POST | `/receipts/{receiptId}/cancel` | Hủy toàn bộ phiếu nháp và thu hồi các nhãn. Không cần body. Trả 204 kể cả khi đã hủy, 409 nếu đã bắt đầu xử lý. |

**Thử trên web**. Đăng nhập tài khoản có quyền ghi, mở **Phiếu nhập**, chọn kho, bấm **Lập phiếu nhập**. Chọn nhà cung cấp hoặc thêm mới, nhập chứng từ nguồn, chọn sản phẩm, lô và quy cách. Nhập số lượng từng thùng rồi bấm **Lưu phiếu nháp**. Mở **Xem và tải QR** để tải ảnh PNG. Từ chi tiết, chọn **Hủy phiếu nháp** và xác nhận nếu cần. Hủy giữ lại lịch sử và không thể hoàn tác.

Ví dụ tạo phiếu có hai thùng dự kiến lần lượt 10 và 5 đơn vị. Thay các ID và hạn dùng bằng dữ liệu tra cứu ở trên. Tạo UUID `requestKey` mới cho mỗi lần lập phiếu và giữ nguyên khi gửi lại cùng yêu cầu.

```json
{
  "requestKey": "ade9f54e-dbe0-4290-ab78-54ab974f63af",
  "supplierId": "0770ba91-7c4b-4ee5-8613-e7eebdfd0a13",
  "plannedDate": "2026-12-27",
  "sourceReference": "HD-001",
  "lines": [{
    "skuId": "1077067c-bdeb-4332-996b-2be07130fd03",
    "lotId": "c176661a-a0c5-4bb8-b228-edcd73c5e465",
    "expiryDate": "2027-12-27",
    "packageProfileId": "8953ead8-ef64-40bf-b93b-4e7db03462cf",
    "cartons": [10, 5]
  }]
}
```

Mỗi phiếu nhận 1–100 dòng, mỗi dòng có 1–100 thùng. Mỗi số trong `cartons` là một số nguyên dương tối đa 9 chữ số và tuân theo sức chứa của quy cách thùng nếu đã khai báo. Máy chủ tính `plannedQty` cho từng dòng. Dùng nguyên giá trị `data.lines[].cartons[].qrToken` để hiển thị QR. Trạng thái ban đầu là `DRAFT`. Lập phiếu chưa ghi kiểm nhận hay biến động tồn.

Gửi lại cùng nội dung, người lập và mã yêu cầu trả lại kết quả tạo ban đầu. Dùng lại mã với nội dung hoặc người lập khác trả 409. Lô lệch hạn dùng trả 409. Thiếu quyền ghi tại kho trả 403. Nếu một dòng sai, toàn bộ phiếu và nhãn của lần lưu đó được hoàn tác.

## Quy ước API dùng chung

- API nghiệp vụ dùng tiền tố `/api/v1`. Backend dùng `ApiResponse<T>` với hai trường `data` và `requestId`. Phản hồi `204 No Content` có body rỗng.
- `GlobalExceptionHandler` trả `application/problem+json` với `code`, `detail`, `requestId` và `errors` theo trường khi có. Dùng `X-Request-Id` để đối chiếu phản hồi với log. [Spring Problem Details](https://docs.spring.io/spring-framework/reference/web/webmvc/mvc-ann-rest-exceptions.html)
- `PagingRequest` mặc định `page=1`, `size=20` và giới hạn `size` trong khoảng 1–100. `PageResponse<T>` trả `items`, `page`, `size`, `totalItems` và `totalPages`. Mỗi chức năng quyết định thứ tự sắp xếp và dùng cùng phạm vi quyền, bộ lọc cho dữ liệu lẫn số đếm.
- Các lớp backend dùng chung nằm ở `backend/src/main/java/vn/waremap/backend/common/`. Frontend dùng `apiGet`, `ApiError` và `PageResponse` từ `frontend/src/shared/api/client.ts`. Vite chuyển tiếp `/api/v1` tới backend local trên cổng `8080`. Nếu backend chạy ở cổng khác, đặt `WAREMAP_API_PROXY_TARGET` trước khi chạy Vite.
- Mở route và bổ sung xác thực khi từng module bắt đầu triển khai.
