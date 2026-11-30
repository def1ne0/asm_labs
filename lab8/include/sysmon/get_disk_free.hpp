#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

#include <asm_bindings/sysmon.h>

namespace sysmon {

struct disk_info {
    std::uint64_t free_bytes;
    std::uint64_t total_bytes;
};

inline std::optional<disk_info> get_disk_free(std::string_view path) noexcept {
    if (!path.data()) {
        return std::nullopt;
    }

    disk_info info;

    if (asm_get_disk_free(path.data(), &info.free_bytes, &info.total_bytes) != 0) {
        return std::nullopt;
    }

    return info;
}

} // namespace sysmon