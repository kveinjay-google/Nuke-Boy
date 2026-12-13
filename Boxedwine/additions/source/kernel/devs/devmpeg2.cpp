#ifdef __EMSCRIPTEN__
#include "boxedwine.h"
#include "../../io/fsvirtualopennode.h"
#include "../bwMpeg2Core.h"
#include "devmpeg2.h"
#include <mutex>
#include <cerrno>
class BwGuestMemory : public BwMpeg2Memory {
public:
    explicit BwGuestMemory(KMemory* memory) : memory(memory) {}
    bool read(uint32_t address, void* dest, uint32_t size) override {
        if (!valid(address,size) || !memory->canRead(address,size)) return false;
        memory->memcpy(dest,address,size); return true;
    }
    bool write(uint32_t address, const void* data, uint32_t size) override {
        if (!writable(address,size)) return false;
        memory->memcpy(address,data,size); return true;
    }
    bool writable(uint32_t address, uint32_t size) override {
        return valid(address,size) && memory->canWrite(address,size);
    }
private:
    bool valid(uint32_t address,uint32_t size) { return address && size && uint64_t(address)+size <= 0x100000000ull; }
    KMemory* memory;
};
class DevMpeg2 : public FsVirtualOpenNode {
public:
    DevMpeg2(const std::shared_ptr<FsNode>& node,U32 flags) : FsVirtualOpenNode(node,flags), decoder(new BwMpeg2Core) {}
    U32 readNative(U8*,U32) override { return -K_EINVAL; }
    U32 writeNative(U8*,U32) override { return -K_EINVAL; }
    void close() override { std::lock_guard<std::mutex> lock(mutex);decoder.reset(); }
    bool isOpen() override { std::lock_guard<std::mutex> lock(mutex);return decoder != nullptr; }
    U32 ioctl(KThread* thread,U32 request) override {
        std::lock_guard<std::mutex> lock(mutex);
        if (request != BW_MPEG2_IOCTL) return -K_ENOTTY;
        if (!decoder) return -K_EBADF;
        if (owner && owner != thread->memory->getData()) return -K_EIO;
        owner=thread->memory->getData();
        CPU* cpu=thread->cpu;
        BwGuestMemory memory(thread->memory);
        BwMpeg2Request command{};
        if (!memory.read(IOCTL_ARG1,&command,sizeof(command))) return -K_EFAULT;
        return decoder->command(memory,command);
    }
private:
    std::mutex mutex;
    void* owner=nullptr;
    std::unique_ptr<BwMpeg2Core> decoder;
};
FsOpenNode* openDevMpeg2(const std::shared_ptr<FsNode>& node,U32 flags,U32) {
    try { return new DevMpeg2(node,flags); }
    catch (const std::bad_alloc&) { errno=ENOMEM;return nullptr; }
}

#endif
