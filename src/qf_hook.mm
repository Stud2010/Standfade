#include "qf.h"
#include <mach/mach.h>
#include <mach/vm_page_size.h>
#include <sys/mman.h>
#include <string.h>

static uint8_t* g_pool = nullptr;
static size_t   g_poolUsed = 0, g_poolSize = 0;
static NSMutableDictionary<NSValue*, NSValue*>* g_hooked = nil;

static void* pool_alloc(size_t n) {
    n = (n + 15) & ~15ull;
    if (!g_pool) {
        g_poolSize = 0x4000;
        g_pool = (uint8_t*)mmap(nullptr, g_poolSize, PROT_READ|PROT_WRITE|PROT_EXEC,
                                MAP_PRIVATE|MAP_ANONYMOUS|MAP_JIT, -1, 0);
        if (g_pool == MAP_FAILED) { g_pool = nullptr; return nullptr; }
    }
    if (g_poolUsed + n > g_poolSize) { qf_log(@"qf: пул трамплинов кончился"); return nullptr; }
    void* p = g_pool + g_poolUsed;
    g_poolUsed += n;
    return p;
}

static void make_writable(void* addr, size_t len) {
    vm_address_t page = (vm_address_t)addr & ~(vm_page_size - 1);
    size_t sz = ((uintptr_t)addr + len) - page;
    sz = (sz + vm_page_size - 1) & ~(vm_page_size - 1);
    kern_return_t kr = vm_protect(mach_task_self(), page, sz, false,
                                  VM_PROT_READ|VM_PROT_WRITE|VM_PROT_COPY);
    if (kr != KERN_SUCCESS) qf_log(@"qf: vm_protect(rw) %d", kr);
}

static void make_exec(void* addr, size_t len) {
    vm_address_t page = (vm_address_t)addr & ~(vm_page_size - 1);
    size_t sz = ((uintptr_t)addr + len) - page;
    sz = (sz + vm_page_size - 1) & ~(vm_page_size - 1);
    vm_protect(mach_task_self(), page, sz, false, VM_PROT_READ|VM_PROT_EXECUTE);
}

// adr/adrp зависят от pc — при переносе кода в трамплин их надо пересчитать.
static bool relocate(uint32_t* ins, uintptr_t from, uintptr_t to, int i) {
    uint32_t v = ins[i];
    // ADR: x0 0..28 : op=0x10000000
    if ((v & 0x9F000000) == 0x10000000) {
        int64_t imm = ((v >> 5) & 0x7FFFF) << 2 | ((v >> 29) & 3);
        if (imm & (1LL << 20)) imm -= (1LL << 21);
        int64_t nv = (int64_t)(from + i*4 + imm) - (int64_t)(to + i*4);
        if (nv < -(1LL<<20) || nv >= (1LL<<20)) return false;
        uint32_t u = (uint32_t)(nv & 0x1FFFFF);
        ins[i] = (v & 0x9F00001F) | ((u & 3) << 29) | ((u >> 2) << 5);
        return true;
    }
    // ADRP: op=0x90000000
    if ((v & 0x9F000000) == 0x90000000) {
        int64_t imm = (((v >> 5) & 0x7FFFF) << 2 | ((v >> 29) & 3)) << 12;
        if (imm & (1LL << 32)) imm -= (1LL << 33);
        int64_t tgt = (int64_t)(from & ~0xFFFULL) + imm;
        int64_t nv = tgt - (int64_t)((to + i*4) & ~0xFFFULL);
        int64_t pages = nv >> 12;
        if (pages < -(1LL<<20) || pages >= (1LL<<20)) return false;
        uint32_t u = (uint32_t)(pages & 0x1FFFFF);
        ins[i] = (v & 0x9F00001F) | ((u & 3) << 29) | ((u >> 2) << 5);
        return true;
    }
    // ветвления/литералы не переносим
    if ((v & 0x7C000000) == 0x14000000) return false;          // b/bl
    if ((v & 0xFF000010) == 0x54000000) return false;          // b.cond
    if ((v & 0x7E000000) == 0x34000000) return false;          // cbz/cbnz
    if ((v & 0x3B000000) == 0x18000000) return false;          // ldr(литерал)
    return true;
}

void* qf_hook(void* target, void* replace) {
    if (!target || !replace) return nullptr;
    if (!g_hooked) g_hooked = [NSMutableDictionary dictionary];
    NSValue* key = [NSValue valueWithPointer:target];
    if (g_hooked[key]) return [g_hooked[key] pointerValue];

    uint8_t* tramp = (uint8_t*)pool_alloc(16 + 16);
    if (!tramp) return nullptr;
    uint32_t* src = (uint32_t*)target;
    uint32_t* dst = (uint32_t*)tramp;
    for (int i = 0; i < 4; i++) dst[i] = src[i];
    for (int i = 0; i < 4; i++) {
        if (!relocate(dst, (uintptr_t)target, (uintptr_t)tramp, i)) {
            qf_log(@"qf: пролог %p не переносится (ins %d), хук отменён", target, i);
            return nullptr;
        }
    }
    // возврат в тело функции: target+16
    uint32_t* tail = dst + 4;
    tail[0] = 0x58000050;                                  // ldr x16, #8
    tail[1] = 0xD61F0200;                                  // br  x16
    *(uint64_t*)(tail + 2) = (uint64_t)((uintptr_t)target + 16);

    make_writable(target, 16);
    src[0] = 0x58000050;                                   // ldr x16, #8
    src[1] = 0xD61F0200;                                   // br  x16
    *(uint64_t*)(src + 2) = (uint64_t)replace;
    make_exec(target, 16);
    __builtin___clear_cache((char*)target, (char*)target + 16);

    g_hooked[key] = [NSValue valueWithPointer:tramp];
    qf_log(@"qf: хук %p -> %p (tramp %p)", target, replace, tramp);
    return tramp;
}

void* qf_patch_branch(void* target, void* replace) {
    if (!target || !replace) return nullptr;
    uint32_t* src = (uint32_t*)target;
    make_writable(target, 16);
    src[0] = 0x58000050;
    src[1] = 0xD61F0200;
    *(uint64_t*)(src + 2) = (uint64_t)replace;
    make_exec(target, 16);
    __builtin___clear_cache((char*)target, (char*)target + 16);
    qf_log(@"qf: прямой хук (без трамплина) %p -> %p", target, replace);
    return target;
}

void qf_unhook(void* target) {
    if (!target || !g_hooked) return;
    NSValue* v = g_hooked[[NSValue valueWithPointer:target]];
    if (!v) return;
    qf_log(@"qf: снятие хука %p пока не поддержано в рантайме", target);
}
