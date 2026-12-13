#ifndef BOXEDWINE_WASM_JIT_LIVE_BUDGET_H
#define BOXEDWINE_WASM_JIT_LIVE_BUDGET_H
#include <cstdint>
#include <vector>
#include <algorithm>

// Source bytes are a deterministic admission proxy, not engine executable RSS.
// A group remains charged until its last installed export is retired.
class WasmJitLiveBudget {
public:
    WasmJitLiveBudget(uint64_t bytes = 0, uint64_t modules = 0) : byteLimit(bytes), moduleLimit(modules) {}
    bool enabled() const { return byteLimit || moduleLimit; }
    bool allows(uint64_t bytes) const {
        return (!byteLimit || (liveBytes <= byteLimit && bytes <= byteLimit - liveBytes)) &&
            (!moduleLimit || groups.size() < moduleLimit);
    }
    // Reserve bookkeeping before browser installation. Commit cannot allocate.
    std::vector<int> prepare(uint64_t bytes, size_t count) {
        if (!enabled() || !allows(bytes)) return {};
        groups.reserve(groups.size() + 1);
        return std::vector<int>(count, 0);
    }
    void commit(uint64_t bytes, std::vector<int>&& slots) {
        if (!enabled()) return;
        liveBytes += bytes;
        groups.push_back({bytes, std::move(slots)});
    }
    void release(int slot) {
        if (!enabled()) return;
        for (auto group = groups.begin(); group != groups.end(); ++group) {
            auto entry = std::find(group->slots.begin(), group->slots.end(), slot);
            if (entry == group->slots.end()) continue;
            *entry = 0;
            if (std::all_of(group->slots.begin(), group->slots.end(), [](int value) { return value == 0; })) {
                liveBytes -= group->bytes;
                groups.erase(group);
            }
            return;
        }
    }
    uint64_t bytes() const { return liveBytes; }
    size_t modules() const { return groups.size(); }
private:
    struct Group { uint64_t bytes; std::vector<int> slots; };
    uint64_t byteLimit = 0, moduleLimit = 0, liveBytes = 0;
    std::vector<Group> groups;
};
#endif
