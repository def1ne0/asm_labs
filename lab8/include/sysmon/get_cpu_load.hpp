#pragma once

#include <optional>
#include <cstdint>

#include "asm_bindings/sysmon.h"

namespace sysmon {

inline std::optional<std::uint32_t> get_cpu_load() noexcept {
    const auto load = asm_get_cpu_load();

    if (load < 0) {
        return std::nullopt;
    }

    return load;
}

} // namespace sysmon
