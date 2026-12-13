#if defined(__EMSCRIPTEN__) || defined(BW_MPEG2_HOST_TEST)
#include "bwMpeg2Core.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <map>
#include <vector>
#include <stdexcept>
#include <mutex>
extern "C" {
#include "../../lib/mpeg2/config.h"
#include "../../lib/mpeg2/include/mpeg2.h"
#include "../../lib/mpeg2/include/attributes.h"
#include "../../lib/mpeg2/libmpeg2/mpeg2_internal.h"
}
namespace {
uint64_t nowUs() {
    return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
bool range(uint32_t address, uint32_t size) { return address && size && uint64_t(address) + size <= 0x100000000ull; }
}
struct BwMpeg2Core::Impl {
    struct Frame {
        BwMpeg2Buffer guest{};
        std::array<std::vector<uint8_t>,3> storage;
        std::array<uint8_t*,3> planes{};
        std::array<uint32_t,3> sizes{};
    };
    mpeg2dec_t* decoder = nullptr;
    std::vector<uint8_t> input;
    bool needsInput = true, failed = false;
    uint32_t stride = 0;
    std::map<std::array<uint32_t,3>,std::unique_ptr<Frame>> frames;
    BwMpeg2Response response{};
    Impl() { static std::once_flag once;std::call_once(once,[] { mpeg2_accel(0); });decoder = mpeg2_init(); if (!decoder) throw std::bad_alloc(); response.version = BW_MPEG2_VERSION; }
    ~Impl() { mpeg2_close(decoder); }
    bool validSequence() const {
        const auto* s = mpeg2_info(decoder)->sequence;
        return s && s->width && s->height && s->chroma_width && s->chroma_height &&
            s->width <= BW_MPEG2_MAX_DIMENSION && s->height <= BW_MPEG2_MAX_DIMENSION &&
            s->chroma_width <= s->width && s->chroma_height <= s->height &&
            s->picture_width <= s->width && s->picture_height <= s->height;
    }
    Frame* knownFrame(void* id) {
        for (const auto& entry : frames) if (entry.second.get()==id) return entry.second.get();
        return nullptr;
    }
    void snapshot(uint32_t state) {
        const mpeg2_info_t* info = mpeg2_info(decoder);
        response.state = state; response.present = 0; response.stride = stride;
        if (info->sequence) { response.present |= 1; response.sequence = *info->sequence; }
        if (info->gop) { response.present |= 2; response.gop = *info->gop; }
        const mpeg2_picture_t* pictures[] = {info->current_picture,info->current_picture_2nd,info->display_picture,info->display_picture_2nd};
        for (unsigned i=0;i<4;++i) if (pictures[i]) { response.present |= 4u << i; response.pictures[i] = *pictures[i]; }
        const mpeg2_fbuf_t* buffers[] = {info->current_fbuf,info->display_fbuf,info->discard_fbuf};
        for (unsigned i=0;i<3;++i) {
            response.buffers[i] = {};
            if (buffers[i] && buffers[i]->id) {
                auto* frame = knownFrame(buffers[i]->id);
                if (!frame) continue;
                response.present |= 64u << i;
                response.buffers[i] = frame->guest;
            }
        }
    }
    void pruneFrames() {
        const mpeg2_info_t* info = mpeg2_info(decoder);
        const mpeg2_fbuf_t* buffers[] = {info->current_fbuf,info->display_fbuf,info->discard_fbuf,decoder->fbuf[0],decoder->fbuf[1],decoder->fbuf[2]};
        for (auto it=frames.begin();it!=frames.end();) {
            bool live = false;
            for (const auto* b : buffers) if (b && b->id == it->second.get()) live = true;
            if (!live) it = frames.erase(it); else ++it;
        }
    }
    int setBuffer(BwMpeg2Memory& memory, const BwMpeg2Buffer& guest) {
        if (!validSequence()) return -22;
        const auto& s = *mpeg2_info(decoder)->sequence;
        if (!stride) stride=mpeg2_stride(decoder,s.width);
        if (stride < s.width || stride > 4096 || (s.chroma_width < s.width && (stride & 1))) return -22;
        uint32_t chromaStride = s.chroma_width < s.width ? stride / 2 : stride;
        std::array<uint32_t,3> sizes{stride*s.height,chromaStride*s.chroma_height,chromaStride*s.chroma_height};
        for (unsigned i=0;i<3;++i) if (!range(guest.planes[i],sizes[i]) || !memory.writable(guest.planes[i],sizes[i])) return -14;
        std::array<uint32_t,3> key{guest.planes[0],guest.planes[1],guest.planes[2]};
        pruneFrames();
        auto it = frames.find(key);
        if (it == frames.end()) {
            uint64_t total = uint64_t(sizes[0])+sizes[1]+sizes[2];
            for (const auto& f : frames) for (uint32_t size : f.second->sizes) total += size;
            if (frames.size() >= 12 || total > BW_MPEG2_MAX_BUFFER_BYTES) return -12;
            auto f = std::make_unique<Frame>(); f->guest = guest; f->sizes = sizes;
            for (unsigned i=0;i<3;++i) {
                f->storage[i].resize(sizes[i]+63);
                uintptr_t address = reinterpret_cast<uintptr_t>(f->storage[i].data());
                f->planes[i] = reinterpret_cast<uint8_t*>((address+63)&~uintptr_t(63));
            }
            it = frames.emplace(key,std::move(f)).first;
        } else if (it->second->sizes != sizes) return -22;
        it->second->guest = guest;
        mpeg2_set_buf(decoder,it->second->planes.data(),it->second.get());
        return 0;
    }
};
BwMpeg2Core::BwMpeg2Core() : impl(new Impl) {}
BwMpeg2Core::~BwMpeg2Core() = default;
int BwMpeg2Core::command(BwMpeg2Memory& memory, const BwMpeg2Request& r) {
    if (r.version != BW_MPEG2_VERSION || r.response_size != sizeof(BwMpeg2Response) ||
        !range(r.response,sizeof(BwMpeg2Response)) || !memory.writable(r.response,sizeof(BwMpeg2Response))) return -22;
    auto& d = *impl;
    if (d.failed && r.op != BW_MPEG2_RESET && r.op != BW_MPEG2_QUERY) return -5;
    try {
        switch (r.op) {
        case BW_MPEG2_QUERY: break;
        case BW_MPEG2_BUFFER: {
            if (!d.needsInput || !r.args[1] || r.args[1] > BW_MPEG2_MAX_INPUT || !range(r.args[0],r.args[1])) return -22;
            uint64_t start=nowUs(); d.input.resize(r.args[1]);
            if (!memory.read(r.args[0],d.input.data(),r.args[1])) return -14;
            mpeg2_buffer(d.decoder,d.input.data(),d.input.data()+d.input.size()); d.needsInput=false;
            d.response.input_us += nowUs()-start; break;
        }
        case BW_MPEG2_PARSE: {
            if (d.needsInput) { d.snapshot(STATE_BUFFER); break; }
            uint64_t start=nowUs(); uint32_t state=mpeg2_parse(d.decoder);
            d.response.decode_us += nowUs()-start;
            if ((state==STATE_SEQUENCE || state==STATE_SEQUENCE_MODIFIED || state==STATE_SEQUENCE_REPEATED) && !d.validSequence()) { d.failed=true; return -22; }
            if (state==STATE_SEQUENCE) {
                // A new sequence follows libmpeg2 header-state reset; the old
                // display frame was drained at INVALID_END/END already.
                for (auto& buffer : d.decoder->fbuf_alloc) {
                    buffer.fbuf.id=nullptr;
                    for (auto& plane : buffer.fbuf.buf) plane=nullptr;
                }
                d.frames.clear();
                d.stride=mpeg2_info(d.decoder)->sequence->width;
            }
            if (state==STATE_BUFFER) d.needsInput=true;
            d.snapshot(state);
            const mpeg2_fbuf_t* display=mpeg2_info(d.decoder)->display_fbuf;
            if ((state==STATE_SLICE || state==STATE_END || state==STATE_INVALID_END) && display && display->id) {
                auto* f=d.knownFrame(display->id);
                if (!f) { d.failed=true; return -5; }
                if (f->guest.id) {
                    start=nowUs();
                    for (unsigned i=0;i<3;++i) if (!memory.writable(f->guest.planes[i],f->sizes[i])) { d.failed=true; return -14; }
                    for (unsigned i=0;i<3;++i) {
                        if (!memory.write(f->guest.planes[i],f->planes[i],f->sizes[i])) { d.failed=true; return -14; }
                        d.response.output_bytes += f->sizes[i];
                    }
                    ++d.response.frames; d.response.output_us += nowUs()-start;
                }
            }
            break;
        }
        case BW_MPEG2_SET_BUF: {
            BwMpeg2Buffer buffer{};
            if (!range(r.args[0],sizeof(buffer)) || !memory.read(r.args[0],&buffer,sizeof(buffer))) return -14;
            int result=d.setBuffer(memory,buffer); if (result) return result;
            break;
        }
        case BW_MPEG2_STRIDE:
            if (!d.validSequence() || r.args[0] < mpeg2_info(d.decoder)->sequence->width || r.args[0]>4096) return -22;
            d.stride=mpeg2_stride(d.decoder,r.args[0]); d.response.stride=d.stride; break;
        case BW_MPEG2_CUSTOM:
            if (r.args[0] != 1) return -22; mpeg2_custom_fbuf(d.decoder,1); break;
        case BW_MPEG2_SKIP:
            if (r.args[0]>1) return -22; mpeg2_skip(d.decoder,r.args[0]); break;
        case BW_MPEG2_RESET:
            if (r.args[0]>1) return -22;
            mpeg2_reset(d.decoder,r.args[0]); d.input.clear(); d.needsInput=true; d.failed=false;
            // Full reset clears libmpeg2 references; partial reset can retain
            // reference pictures, so preserve their native buffers.
            if (r.args[0]) { d.frames.clear(); d.stride=0; }
            d.snapshot(STATE_BUFFER); break;
        default: return -25;
        }
        return memory.write(r.response,&d.response,sizeof(d.response)) ? 0 : -14;
    } catch (const std::bad_alloc&) { d.failed=true; return -12; }
}

#endif
