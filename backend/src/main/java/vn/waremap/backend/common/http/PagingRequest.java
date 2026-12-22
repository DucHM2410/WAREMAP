package vn.waremap.backend.common.http;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;

public record PagingRequest(@Min(1) Integer page, @Min(1) @Max(100) Integer size) {

    public PagingRequest {
        page = page == null ? 1 : page;
        size = size == null ? 20 : size;
    }

    public long offset() {
        return (page - 1L) * size;
    }
}
