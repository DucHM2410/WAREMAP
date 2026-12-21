# Kiến trúc công nghệ và hạ tầng WareMap — bản demo hiện tại

Hai hình PNG có tỉ lệ 16:9 để chèn vào slide. Bản SVG phù hợp phóng to và chỉnh sửa bằng công cụ thiết kế. Đây là cách phân tầng để trình bày kiến trúc; các tầng nghiệp vụ và dữ liệu không phải các dịch vụ backend độc lập.

## Nội dung thuyết trình cho hình 1

WareMap được viết bằng TypeScript, xây dựng giao diện với React 19 và Tailwind CSS 4. Three.js kết hợp React Three Fiber và Drei phục vụ bản đồ và thiết kế kho 3D. Thư viện qrcode tạo nhãn; jsQR đọc QR từ ảnh; đọc QR camera dùng BarcodeDetector khi trình duyệt hỗ trợ. Nghiệp vụ tồn kho, lô hàng, FEFO và chuyển kho được xử lý trong trình duyệt bằng TypeScript và trạng thái React. LocalStorage lưu dữ liệu demo dưới dạng JSON.

## Nội dung thuyết trình cho hình 2

Nhóm phát triển bằng Vite trên máy lập trình. Khi code được push hoặc merge lên nhánh main của GitHub, GitHub Actions cài dependencies, kiểm tra TypeScript và build ứng dụng trong `frontend/`. Kết quả ở `frontend/dist/` được phát hành lên GitHub Pages. Người dùng truy cập link HTTPS để tải ứng dụng và chạy trên trình duyệt của mình.

Dữ liệu thao tác trong bản demo lưu tại từng trình duyệt. Workflow GitHub Actions hiện build frontend trên Ubuntu với Node.js 24.13.1 từ `.nvmrc`. Hai hình minh họa ghi lại cấu hình demo ở thời điểm tạo.

## Giới hạn cần nói đúng khi báo cáo

- Chưa có backend / API nghiệp vụ và cơ sở dữ liệu tập trung.
- Đăng nhập, phân quyền và xét duyệt tài khoản là mô phỏng cục bộ.
- Chưa đồng bộ vận hành giữa nhiều thiết bị.
- POS, Zalo OA và thanh toán chưa kết nối dịch vụ thực tế.
- Không đưa blockchain, Kubernetes, PostgreSQL, JWT hoặc payment gateway vào phần công nghệ đã triển khai vì repo hiện tại chưa triển khai các thành phần này.

## Căn cứ trong repository

- `frontend/package.json` khai báo công nghệ và dependencies.
- `frontend/src/main.tsx` và `frontend/src/app/store.tsx` là điểm vào của React và phần lưu trữ LocalStorage.
- `frontend/src/features/putaway/ScanInput.tsx` và `frontend/src/features/putaway/readQrImage.ts` phục vụ đọc QR.
- `frontend/vite.config.ts` cấu hình môi trường phát triển và build.
- `.github/workflows/deploy-pages.yml` triển khai từ main lên GitHub Pages.
