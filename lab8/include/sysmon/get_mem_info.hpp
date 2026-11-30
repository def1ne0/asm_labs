#pragma once

#include <cstdint> // std::int64_t
#include <optional> // std::optional

#include <asm_bindings/sysmon.h>

namespace sysmon {

struct mem_info {
    std::int64_t total_kb;
    std::int64_t avail_kb;
};

inline std::optional<mem_info> get_mem_info() noexcept {
    std::int64_t total, avail;

    if (asm_get_mem_info(&total, &avail) != 0) {
        return std::nullopt;
    }

    return {{.total_kb = total, .avail_kb = avail}};
}

} // namespace sysmon
