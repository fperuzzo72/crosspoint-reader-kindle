#pragma once

// ESP-IDF's capability-aware allocator.
//
// On the ESP32 the capability bits pick between internal SRAM, DMA-safe memory
// and PSRAM, which are genuinely different and genuinely scarce. Linux has one
// heap and 256 MB of it, so the bits are accepted and ignored.

#include <cstdlib>
#include <cstring>

#include <cstdint>

#define MALLOC_CAP_8BIT (1 << 2)
#define MALLOC_CAP_DMA (1 << 3)
#define MALLOC_CAP_SPIRAM (1 << 10)
#define MALLOC_CAP_INTERNAL (1 << 11)
#define MALLOC_CAP_DEFAULT (1 << 12)

inline void* heap_caps_malloc(const size_t size, const uint32_t) { return malloc(size); }
inline void* heap_caps_calloc(const size_t n, const size_t size, const uint32_t) { return calloc(n, size); }
inline void* heap_caps_realloc(void* p, const size_t size, const uint32_t) { return realloc(p, size); }
inline void heap_caps_free(void* p) { free(p); }
// free_size and largest_free_block both report MemAvailable: what the kernel
// says a new allocation can have, reclaimable page cache included. They agree
// because a process with virtual memory has no fragmentation ceiling to
// report. minimum_free_size is a genuine low-water mark, sampled on each call.
size_t heap_caps_get_free_size(uint32_t caps);
size_t heap_caps_get_largest_free_block(uint32_t caps);
size_t heap_caps_get_total_size(uint32_t caps);
size_t heap_caps_get_minimum_free_size(uint32_t caps);

// This process's resident set size. Not part of the ESP-IDF API: the
// heap_caps_* numbers above are about how much room is left, and none of them
// answers whether WE are the ones using it up.
size_t kindleProcessRssBytes();
