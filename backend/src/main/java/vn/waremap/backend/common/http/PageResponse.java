package vn.waremap.backend.common.http;

import java.util.List;

public record PageResponse<T>(List<T> items, int page, int size, long totalItems, long totalPages) {

    public static <T> PageResponse<T> of(List<T> items, PagingRequest request, long totalItems) {
        long totalPages = Math.ceilDiv(totalItems, request.size());
        return new PageResponse<>(items, request.page(), request.size(), totalItems, totalPages);
    }
}
