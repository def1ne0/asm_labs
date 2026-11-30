#pragma once

#include <cassert>
#include <cstddef>
#include <array>

namespace sysmon {

template <std::size_t MaxLen>
struct  fixed_string {
    std::array<char, MaxLen + 1> data_;
    std::size_t len_;

    [[nodiscard]] constexpr const char* data() const noexcept {
        return data_.data();
    }

    [[nodiscard]] constexpr char* data() noexcept {
        return data_.data();
    }

    [[nodiscard]] constexpr std::string_view view() const noexcept {
        return std::string_view(data_.data(), len_);
    }

    [[nodiscard]] constexpr const char* c_str() const noexcept {
        return data_.data();
    }
};

} // namespace sysmon