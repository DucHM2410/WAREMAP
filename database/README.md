# WareMap · PostgreSQL migrations

Schema `waremap` triển khai 37 bảng nghiệp vụ theo ERD và từ điển dữ liệu v1.2. SQL dùng UUID, số lượng nguyên theo đơn vị cơ sở của SKU, kích thước centimet, ngày hết hạn theo lịch của kho và `timestamptz` cho sự kiện.

## Thứ tự áp dụng

| Iter | Migration | Phạm vi |
| --- | --- | --- |
| 1 | `V001__iter1_foundation_and_opening.sql` | Doanh nghiệp, người dùng và quyền theo kho. Kho, kệ, tầng và ô. SKU, lô, quy cách có phiên bản, tồn theo ô, sổ tồn và ghi tồn đầu kỳ. |
| 2 | `V002__iter2_receiving_count_and_capacity.sql` | QR, thùng, biên bản thực đếm, ngoại lệ, cất hàng, kiểm sức chứa, xuất hàng, FEFO và kiểm kê. |
| 3 | `V003__iter3_transfers_and_integrity.sql` | Đóng và gửi thùng, giữ tồn tại ô nguồn, nhận và xác minh tại kho đích, nhận điều chỉnh, thông báo và ràng buộc toàn vẹn bổ sung. |
| 1 | `V004__account_authentication.sql` | Đăng nhập, thu hồi phiên và đọc quyền kho. Schema riêng `waremap_auth` lưu mã băm mật khẩu và mã phiên bản để thu hồi phiên. |
| 1 | `V005__staff_membership.sql` | Mời nhân viên, nhận lời mời, gán quyền từng kho và khóa thành viên theo doanh nghiệp. |
| 1 | `V006__registration_review.sql` | Tiếp nhận hồ sơ, xét duyệt, cấp gói, giới hạn kho và kích hoạt Chủ doanh. |
| 1 | `V007__organization_industry_and_audit.sql` | Cấu hình ngành theo doanh nghiệp và phân quyền xem nhật ký quản trị. |
| 2 | `V008__supplier_receipt_drafts.sql` | Tra cứu danh mục nhập, tạo nhà cung cấp và lập phiếu nháp kèm nhãn từng thùng. |
| 2 | `V009__supplier_receipt_management.sql` | Danh sách và chi tiết phiếu nhập theo kho, hủy nháp và thu hồi QR. |

Dùng PostgreSQL 18. Chín file này là bộ khởi tạo cho database mới. Nếu môi trường lâu dài đã dùng bộ 10 file trước, giữ lịch sử đó và lập migration tiếp nối cho môi trường ấy. Sau khi một migration đã áp dụng vào môi trường chung, thay đổi mới được thêm bằng một phiên bản mới. Flyway lưu các phiên bản đã chạy cùng checksum. [Tài liệu Flyway về versioned migrations](https://documentation.red-gate.com/flyway/flyway-concepts/migrations/versioned-migrations)

### Áp dụng bằng Flyway

Repo có Maven project tại `database/pom.xml` để chạy Flyway. Các bước tạo PostgreSQL local, cấp tài khoản, chạy chín migration và xác nhận kết quả nằm trong [Hướng dẫn Flyway cho Lâm, Hùng và Đức](FLYWAY_LOCAL.md).

Flyway giữ bảng lịch sử trong `public`, còn dữ liệu WareMap nằm trong `waremap`. Giao dịch của Flyway áp dụng toàn bộ SQL của từng iter hoặc hoàn tác iter nếu có lỗi. [Tài liệu Flyway về giao dịch migration](https://documentation.red-gate.com/flyway/flyway-concepts/migrations)

### Chạy SQL trên database thử nghiệm

Với một database trống dành riêng cho kiểm thử bằng `psql`, chạy từ thư mục gốc repo:

```powershell
Get-ChildItem database/migrations/V*.sql | Sort-Object Name | ForEach-Object {
    psql -X -v ON_ERROR_STOP=1 --single-transaction -d waremap -f $_.FullName
    if ($LASTEXITCODE -ne 0) { throw "Migration failed: $($_.Name)" }
}
```

Tài khoản chạy migration sở hữu schema. Cấp quyền gọi các lệnh nghiệp vụ cho tài khoản backend riêng sau khi áp dụng đủ migration:

```powershell
psql -X -d waremap -v backend_role=waremap_backend -f database/grant_backend.sql
```

Backend truyền `actor` lấy từ phiên đăng nhập đã xác thực. Quyền gọi hàm là quyền của backend. Mỗi hàm công khai kiểm tra phạm vi kho khi thao tác. Mã QR chỉ nhận diện lô, thùng hoặc ô. V008 cấp quyền tạo nhà cung cấp và lập phiếu nhập nháp qua các hàm riêng. Các API này dùng SKU, lô và quy cách đã có trong danh mục doanh nghiệp.

## Database dùng trong nhóm

- Lâm, Hùng và Đức phát triển trên PostgreSQL riêng, dùng cùng bộ migration trong Git. Mỗi người có thể tự nạp dữ liệu thử và thử thay đổi trên nhánh của mình.
- Khi cần thử liên máy hoặc ghép kho gửi với kho nhận, dùng một PostgreSQL staging trên cloud với dữ liệu thử. Sau khi PR được merge, một job triển khai hoặc một người phụ trách chạy Flyway cho staging. Cấu hình staging trên backend và giữ thông tin kết nối ngoài Git.
- Thêm migration theo phiên bản mới sau `V009`. Khi hai PR cùng có migration, chốt thứ tự trước khi merge. Đưa dữ liệu mẫu dùng chung vào script seed riêng để nhóm có thể tạo lại cùng kịch bản ở máy cá nhân.

## Hợp đồng ghi tồn

- Mỗi lần xác nhận có một `command_key` trong doanh nghiệp. Khóa trùng và cùng nội dung trả lại kết quả đã ghi khi người gọi còn quyền. Khóa trùng khác nội dung bị từ chối. Trạng thái chứng từ và khóa của thùng chặn thao tác lặp bằng khóa mới.
- Chứng từ ghi tồn khóa phiếu trước, sau đó khóa ô theo ID khi cần rồi khóa số dư liên quan. Nhận thêm và nhận muộn khóa ngoại lệ gốc trước khi cấp lượng. Giữ hàng chưa thay đổi số lượng tại ô. Gửi thùng chuyển lượng từ ô nguồn sang đang vận chuyển. Chỉ khi kiểm nhận hàng hợp lệ mới chuyển sang chờ cất.
- Sổ tồn cập nhật số dư trong cùng giao dịch. Các đầu bút toán tại ô phải có phân bổ nhóm đủ lượng. Vỏ thùng chưa dọn vẫn chiếm chỗ khi số sản phẩm trong đó bằng 0. Hàm `remove_empty_shell` ghi lịch sử dọn vỏ và tăng phiên bản bố trí ô.
- Lệnh cất và kiểm kê tăng nhận một phương án đặt theo trục của ô. Trường `x`, `y`, `z` là toạ độ centimet. `cols` và `rows` là số hàng rời theo chiều rộng và sâu. `rotate` xoay 90° trên mặt kệ. `support` là UUID nhóm đỡ khi xếp chồng. `separated` xác nhận đã tách vùng và nhãn khi dùng chung ô với lô khác. Với bao bì chưa đo, dùng `unit_w`, `unit_d`, `unit_h` cho số đo tại chỗ.
- Gọi `put_carton` hoặc `approve_count` với `finalize=false` để xem trước. Với `NEEDS_ONSITE`, lệnh cuối gửi UUID kết quả xem trước, đúng phương án và lý do xác nhận. Nếu ô đổi phiên bản, lần xác nhận cũ mất hiệu lực. Kết quả `NO_FIT` được lưu thành lần kiểm tra và không ghi tồn. Cách kiểm hình học dựa trên phương án đặt được yêu cầu, với xác nhận chịu tải do kho phụ trách.
- Khi nhận hàng, dùng danh sách `items` gồm `class`, `qty`, `lot` nếu nhận diện được và `label` cho mã/nhãn đọc tại chỗ. Mảng rỗng biểu thị thùng thực tế đã đến với số đếm 0. Thùng chưa đến chưa có biên bản đếm. Xác minh phần chưa rõ giữ nguyên biên bản gốc và chỉ giảm đang vận chuyển theo lượng đúng thuộc số gửi.
- FEFO trả thứ tự gợi ý theo hạn dùng và mốc nhận hợp lệ đầu tiên tại kho. Phiếu xuất xác thực lại mã ô, mã lô, hạn và lượng khả dụng khi ghi. Kênh Zalo OA có bảng cấu hình và hàng đợi, việc gửi thuộc tiến trình tích hợp.

## Chạy nghiệm thu

Cần `psql` và Node.js trong PATH. Chỉ dùng database thử nghiệm trống. Tài khoản thử cần tạo được schema và role tạm cho kiểm tra quyền. Runner kiểm tra tên database bắt đầu với `wm_test_` và chưa có schema WareMap:

```powershell
# PGHOST, PGPORT, PGUSER và phương thức xác thực theo môi trường PostgreSQL thử nghiệm
$env:PGDATABASE = 'wm_test_waremap'
createdb $env:PGDATABASE
node database/tests/run.mjs
```

Để kiểm thử database mới mà Flyway đã áp dụng đủ migration, dùng `node database/tests/run.mjs --pre-migrated`. Cả hai cách đều nạp bộ dữ liệu thử trên database có tên bắt đầu bằng `wm_test_`.

| Ca | Kết quả kiểm trên PostgreSQL 18.6 |
| --- | --- |
| AC-01 | Quyền khác nhau ở hai kho, xem phiếu đúng phạm vi, chặn liên kết khác doanh nghiệp, thu hồi quyền có hiệu lực. |
| AC-02 | Một đợt đầu kỳ được ghi, kể cả khi hai kết nối cùng duyệt với mã đợt khác nhau. Dữ liệu sai ở cuối đợt hoàn tác cả đợt. |
| AC-03 | Khai 10, nhận 9, ô đầy giữ 9 ở chờ cất. Cất thành công rồi xuất 3 còn 6. Sai QR ô hoặc lô bị chặn. |
| AC-04 | Một ô chỉ đủ cho một trong hai lượt cất đồng thời. Vỏ thùng chiếm nguyên vùng. Xác nhận thực địa cũ và xếp chồng khi thiếu số đo bị chặn. |
| AC-05 | Kiểm kê cũ cần đếm lại. Điều chỉnh dưới mức giữ hoặc làm vượt sức chứa bị chặn. Lần duyệt hợp lệ mới ghi tăng tồn. |
| AC-06 | Đóng 12 + 8 giữ đúng số lượng. Gỡ thùng trả lại lượng giữ và hủy QR. Gửi chỉ ghi một lần. Kho nguồn còn 5, đang chuyển 20. |
| AC-07 | Xác minh đúng chuyển 8 về chờ cất một lần. Xác minh sai ghi cách ly và giữ nguyên lượng đang vận chuyển. Biên bản đếm gốc được giữ. |
| AC-08 | Kiểm nhận và cất lần lượt 12 và 7. Phiếu chỉ đóng sau khi duyệt thiếu 1 và hết lượng đang chuyển hoặc chờ cất. |
| AC-09 | Hai lượt nhận muộn chỉ dùng được một suất còn lại. Nhận hàng thừa đã cách ly chuyển đúng 1 từ cách ly sang chờ cất. |

Runner còn đối chiếu toàn bộ số dư với sổ, nhóm trong ô và lượng giữ. Các ca bổ sung kiểm tra thùng đến rỗng, dọn vỏ, từ chối kiểm kê, khóa lịch sử, chứng từ sai đường đi và quyền tài khoản backend. Ba ca đồng thời bắt buộc quan sát kết nối thứ hai đang chờ khóa PostgreSQL trước khi giải phóng giao dịch thứ nhất.

Phạm vi kiểm thử là schema và đường ghi SQL. Tích hợp đăng nhập, luồng giao diện, dữ liệu chuyển từ bản web và gửi thông báo qua nhà cung cấp nằm ở bước kết nối backend.

Tham khảo [ràng buộc PostgreSQL](https://www.postgresql.org/docs/18/ddl-constraints.html), [khóa giao dịch](https://www.postgresql.org/docs/18/explicit-locking.html) và [phân quyền hàm PostgreSQL](https://www.postgresql.org/docs/18/sql-createfunction.html).
