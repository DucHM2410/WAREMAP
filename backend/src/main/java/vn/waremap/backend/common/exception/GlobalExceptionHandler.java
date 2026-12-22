package vn.waremap.backend.common.exception;

import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.ConcurrencyFailureException;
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
