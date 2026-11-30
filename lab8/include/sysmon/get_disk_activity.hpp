#pragma once

#include <cstdint>
#include <optional>

#include "asm_bindings/sysmon.h"

namespace sysmon {

struct disk_activity {
    std::uint64_t rd_sectors;
    std::uint64_t wr_sectors;
};

inline std::optional<disk_activity> get_disk_activity() noexcept {
    disk_activity info;

    if (asm_get_disk_activity(&info.rd_sectors, &info.wr_sectors) != 0) {
        return std::nullopt;
    }

    return info;
}

} // namespace sysmon