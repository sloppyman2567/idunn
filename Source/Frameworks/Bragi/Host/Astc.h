// ASTC, the compressed textures of iPhones, to plain RGBA with 8 bits for each color.
// Desktop graphics cards cannot read them, and Indium does not know them.
#pragma once

#include <cstdint>
#include <vector>

namespace Astc {

// How many pixels a block of 16 bytes has. Empty for a format that is not ASTC, or that
// is one of the HDR ones, which only newer iPhones have.
struct Format {
    int width = 0, height = 0;
    bool is_srgb = false;
    explicit operator bool() const { return width != 0; }
};
Format format_of(uint64_t format); // one of Metal's numbers

// The pixels of a region, with no space between rows and images. The bytes between rows
// of blocks and between images are Metal's bytesPerRow and bytesPerImage. Throws if
// `length` bytes are not enough.
std::vector<uint8_t> decode(const Format &format, const uint64_t (&size)[3], const void *blocks, uint64_t length, uint64_t row_bytes,
                            uint64_t image_bytes);

} // namespace Astc
