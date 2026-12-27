package vn.waremap.backend.common.exception;

import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.ConcurrencyFailureException;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ResponseEntity;
import org.springframework.validation.method.ParameterErrors;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.ServletWebRequest;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.method.annotation.HandlerMethodValidationException;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;
import vn.waremap.backend.common.http.RequestIdFilter;

import java.util.LinkedHashMap;
import java.util.Map;

@RestControllerAdvice
public final class GlobalExceptionHandler extends ResponseEntityExceptionHandler {

    private static final Logger LOG = LoggerFactory.getLogger(GlobalExceptionHandler.class);
    private static final String INVALID_INPUT = "Dữ liệu đầu vào không hợp lệ.";

    @ExceptionHandler(ApiException.class)
    public ResponseEntity<Object> applicationError(ApiException error, HttpServletRequest request) {
        return ResponseEntity.status(error.status())
                .body(ApiProblems.create(error.status(), error.code(), error.getMessage(), request));
    }

    @ExceptionHandler(ConcurrencyFailureException.class)
    public ResponseEntity<Object> concurrent(HttpServletRequest request) {
        return ResponseEntity.status(HttpStatus.CONFLICT).body(ApiProblems.create(HttpStatus.CONFLICT,
                "CONCURRENT_CHANGE", "Dữ liệu đang thay đổi. Vui lòng tải lại.", request));
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<Object> unexpected(Exception error, HttpServletRequest request) {
        return internal(error, HttpStatus.INTERNAL_SERVER_ERROR, new HttpHeaders(), request);
    }

    @ExceptionHandler(DataAccessException.class)
    public ResponseEntity<Object> databaseError(DataAccessException error, HttpServletRequest request) {
        if (error.getMostSpecificCause() instanceof java.sql.SQLException sql && sql.getSQLState() != null) {
            ApiException problem = switch (sql.getSQLState()) {
                case "P2009" -> new ApiException(HttpStatus.NOT_FOUND, "RECEIPT_NOT_FOUND",
                        "Không tìm thấy phiếu nhập tại kho này.");
                case "P2010" -> new ApiException(HttpStatus.CONFLICT, "RECEIPT_NOT_DRAFT",
                        "Phiếu đã được xử lý. Chỉ có thể hủy phiếu nháp.");
                case "P2001" -> new ApiException(HttpStatus.FORBIDDEN, "ACCESS_DENIED",
                        "Bạn cần quyền ghi tại kho nhận.");
                case "P2002" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_SUPPLIER",
                        "Hãy kiểm tra nhà cung cấp của doanh nghiệp.");
                case "P2003" -> new ApiException(HttpStatus.CONFLICT, "SUPPLIER_CODE_IN_USE",
                        "Mã nhà cung cấp đã tồn tại.");
                case "P2004" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_RECEIPT_ITEM",
                        "Hãy kiểm tra lại sản phẩm, lô và quy cách đóng gói.");
                case "P2005" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_RECEIPT",
                        "Hãy kiểm tra ngày, chứng từ nguồn và dòng hàng của phiếu nhập.");
                case "P2006" -> new ApiException(HttpStatus.CONFLICT, "RECEIPT_KEY_REUSED",
                        "Mã yêu cầu đã được dùng cho phiếu nhập khác.");
                case "P2007" -> new ApiException(HttpStatus.CONFLICT, "LOT_EXPIRY_MISMATCH",
                        "Hạn dùng khác với hồ sơ lô. Hãy đối chiếu trước khi lưu.");
                case "P2008" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_CARTON_QUANTITY",
                        "Số lượng từng thùng phải là số nguyên dương và phù hợp quy cách.");
                case "P1201" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_INDUSTRY",
                        "Ngành hàng không được hỗ trợ.");
                case "P1202" -> new ApiException(HttpStatus.BAD_REQUEST, "REASON_REQUIRED",
                        "Hãy nhập lý do đổi ngành hàng.");
                case "P1101" -> new ApiException(HttpStatus.FORBIDDEN, "ADMIN_REQUIRED",
                        "Thao tác này cần quyền Quản trị WareMap.");
                case "P1102" -> new ApiException(HttpStatus.NOT_FOUND, "REQUEST_NOT_FOUND",
                        "Không tìm thấy yêu cầu đăng ký.");
                case "P1103" -> new ApiException(HttpStatus.CONFLICT, "WAREHOUSE_LIMIT",
                        "Gói hiện tại không cho phép mở thêm kho.");
                case "P1001" -> new ApiException(HttpStatus.FORBIDDEN, "ACCESS_DENIED",
                        "Thao tác này cần quyền Chủ doanh tại doanh nghiệp đã chọn.");
                case "P1002" -> new ApiException(HttpStatus.CONFLICT, "SUBSCRIPTION_REQUIRED",
                        "Doanh nghiệp cần gói dịch vụ còn hiệu lực để thêm nhân viên.");
                case "P1003" -> new ApiException(HttpStatus.CONFLICT, "STAFF_LIMIT",
                        "Đã hết hạn mức nhân viên, bao gồm cả lời mời đang chờ.");
                case "P1004" -> new ApiException(HttpStatus.BAD_REQUEST, "INVALID_GRANT",
                        "Hãy kiểm tra lại kho và vai trò được chọn.");
                case "P1005" -> new ApiException(HttpStatus.CONFLICT, "ALREADY_INVITED",
                        "Email đã là thành viên hoặc đang có lời mời tại doanh nghiệp này.");
                case "P1006" -> new ApiException(HttpStatus.GONE, "INVITATION_UNAVAILABLE",
                        "Lời mời đã hết hạn, đã được sử dụng hoặc đã bị thu hồi.");
                case "P1007" -> new ApiException(HttpStatus.CONFLICT, "CONCURRENT_CHANGE",
                        "Dữ liệu đã thay đổi. Vui lòng tải lại trước khi tiếp tục.");
                default -> null;
            };
            if (problem != null) return applicationError(problem, request);
        }
        return unexpected(error, request);
    }

    @Override
    protected ResponseEntity<Object> handleExceptionInternal(
            Exception error, Object body, HttpHeaders headers, HttpStatusCode status, WebRequest request) {
        var servletRequest = ((ServletWebRequest) request).getRequest();
        if (status.is5xxServerError()) {
            return internal(error, status, headers, servletRequest);
        }
        Map<String, String> fields = new LinkedHashMap<>();
        if (error instanceof MethodArgumentNotValidException validation) {
            validation.getFieldErrors().forEach(item -> fields.putIfAbsent(item.getField(),
                    item.isBindingFailure() ? "Giá trị không hợp lệ." : item.getDefaultMessage()));
        } else if (error instanceof HandlerMethodValidationException validation) {
            validation.getParameterValidationResults().forEach(parameter -> {
                if (parameter instanceof ParameterErrors beanErrors) {
                    beanErrors.getFieldErrors().forEach(item ->
                            fields.putIfAbsent(item.getField(), item.getDefaultMessage()));
                } else {
                    String name = parameter.getMethodParameter().getParameterName();
                    parameter.getResolvableErrors().forEach(item -> fields.putIfAbsent(name, item.getDefaultMessage()));
                }
            });
        }
        var problem = ApiProblems.create(status,
                !fields.isEmpty() ? "VALIDATION_FAILED" : "REQUEST_FAILED",
                status.value() == 400 ? INVALID_INPUT : "Không thể thực hiện yêu cầu.", servletRequest);
        if (!fields.isEmpty()) {
            problem.setProperty("errors", fields);
        }
        return new ResponseEntity<>(problem, headers, status);
    }

    private ResponseEntity<Object> internal(Exception error, HttpStatusCode status, HttpHeaders headers,
                                             HttpServletRequest request) {
        LOG.error("Request failed, id={}", RequestIdFilter.requestId(request), error);
        return new ResponseEntity<>(ApiProblems.create(status, "INTERNAL_ERROR",
                "Hệ thống chưa thể xử lý yêu cầu.", request), headers, status);
    }
}
