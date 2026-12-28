// Uses parts of Indium that are not in its public headers: only they can make memory
// that others import.
#include "Picture.h"

#include <indium/device.private.hpp>
#include <indium/dmabuf-export.private.hpp>

#include <algorithm>

#include <poll.h>

namespace {
constexpr uint64_t LINEAR = 0; // DRM_FORMAT_MOD_LINEAR
}

Picture::Picture(std::unique_ptr<Indium::DMABufImage> memory, std::shared_ptr<Indium::Texture> image)
    : memory(std::move(memory)), image(std::move(image)) {}
Picture::~Picture() = default;

std::shared_ptr<Picture> Picture::create(const std::shared_ptr<Indium::Device> &device, const Indium::TextureDescriptor &descriptor) {
    // With several graphics cards, GTK may use another one, and nothing tells which.
    static const auto cards = [] {
        const auto all = Indium::copyAllDevices();
        return std::count_if(all.begin(), all.end(), [](const auto &one) { return one->deviceType() != Indium::DeviceType::CPU; });
    }();
    if (cards != (device->deviceType() == Indium::DeviceType::CPU ? 0 : 1)) return nullptr;

    Indium::DMABufImage::Descriptor wanted;
    // The bytes of an sRGB picture are the same, and GTK takes all as sRGB.
    wanted.format = VK_FORMAT_B8G8R8A8_UNORM;
    wanted.width = static_cast<uint32_t>(descriptor.width);
    wanted.height = static_cast<uint32_t>(descriptor.height);
    wanted.usage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    wanted.modifiers = {LINEAR}; // Indium only imports these
    auto memory = Indium::DMABufImage::createForLinearVulkanPeer(std::static_pointer_cast<Indium::PrivateDevice>(device), wanted, nullptr);
    if (!memory) return nullptr;
    const auto &made = memory->exported();
    auto image = device->newTextureWithDMABuf(descriptor, made.fd, made.offset, made.pitch);
    if (!image) return nullptr;
    return std::shared_ptr<Picture>(new Picture(std::move(memory), std::move(image)));
}

bragi_picture Picture::facts() const {
    const auto &made = memory->exported();
    return {made.modifier, made.fourcc, made.width, made.height, made.offset, made.pitch, made.fd};
}

// GTK lets go of a picture when the card has finished with it. The kernel knows of
// other readers: a DMA-BUF is writable when all have finished (its driver-api/dma-buf.rst).
bool Picture::is_shown() const {
    pollfd file{memory->exported().fd, POLLOUT, 0};
    return users > 0 || poll(&file, 1, 0) == 0;
}
