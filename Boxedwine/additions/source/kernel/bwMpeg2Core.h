#ifndef BW_MPEG2_CORE_H
#define BW_MPEG2_CORE_H
#include <cstdint>
#include <memory>
#include "../../lib/mpeg2/bw_protocol.h"
class BwMpeg2Memory {
public:
    virtual ~BwMpeg2Memory() = default;
    virtual bool read(uint32_t address, void* dest, uint32_t size) = 0;
    virtual bool write(uint32_t address, const void* data, uint32_t size) = 0;
    virtual bool writable(uint32_t address, uint32_t size) = 0;
};
// One decoder per open file. No global guest handles or guest pointers retained.
class BwMpeg2Core {
public:
    BwMpeg2Core();
    ~BwMpeg2Core();
    int command(BwMpeg2Memory& memory, const BwMpeg2Request& request);
private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};
#endif
