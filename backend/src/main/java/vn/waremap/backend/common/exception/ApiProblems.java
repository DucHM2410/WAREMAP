package vn.waremap.backend.common.exception;

import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ProblemDetail;
import vn.waremap.backend.common.http.RequestIdFilter;

import java.net.URI;

public final class ApiProblems {

    private ApiProblems() {}

    public static ProblemDetail create(HttpStatusCode status, String code, String detail, HttpServletRequest request) {
        var problem = ProblemDetail.forStatusAndDetail(status, detail);
        problem.setProperty("code", code);
        var requestId = RequestIdFilter.requestId(request);
        if (requestId != null) {
            problem.setInstance(URI.create("urn:uuid:" + requestId));
            problem.setProperty("requestId", requestId);
        }
        return problem;
    }
}
