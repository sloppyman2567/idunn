// A picture whose memory the graphics card draws into and GTK shows, without a copy.
#pragma once

#include <indium/indium.hpp>

#include <atomic>
#include <cstdint>
#include <memory>

namespace Indium {
class DMABufImage;
}

// What GTK has to know. Source/HostMetal.rs has the same structure.
struct bragi_picture {
    uint64_t modifier;
    uint32_t fourcc, width, height, offset, row_bytes;
    int32_t file; // a DMA-BUF, which stays the picture's
};

class Picture {
public:
    // Nothing if the device cannot do that, or if it is not certain that GTK uses the same one.
    static std::shared_ptr<Picture> create(const std::shared_ptr<Indium::Device> &device, const Indium::TextureDescriptor &descriptor);
    ~Picture();

    // For the commands that draw into it.
    const std::shared_ptr<Indium::Texture> &texture() const { return image; }
    bragi_picture facts() const;
    // Whether GTK or its commands for the graphics card still read it.
    bool is_shown() const;
    std::atomic<int> users{0};

private:
    Picture(std::unique_ptr<Indium::DMABufImage> memory, std::shared_ptr<Indium::Texture> image);
    std::unique_ptr<Indium::DMABufImage> memory;
    std::shared_ptr<Indium::Texture> image;
};
