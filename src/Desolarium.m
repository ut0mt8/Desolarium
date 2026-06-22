//
//  Desolarium.m
//
//  Disables the SwiftUI/Solarium feature flag.
//
//  App targeting is handled by Ammonia's whitelist — libDesolarium.dylib.whitelist
//  lists the processes to inject into (default: Finder), so this code does NO
//  per-app gating: if it's loaded, it acts. To target more apps, edit the
//  whitelist (no rebuild).
//
//  Feature flags are gated behind os_feature_enabled(domain, feature) ->
//  _os_feature_enabled_impl() in libSystem. That symbol isn't exported for
//  normal linking and is called from inside the dyld shared cache, so interpose
//  and fishhook can't reach it. We resolve it at runtime via dlsym (PAC-stripped)
//  and inline-patch its prologue with an absolute branch to our hook. Both the
//  2-arg impl and 3-arg "simple" variants are hooked. Confirmed on macOS 26.
//
//  Requires the Ammonia injector.
//

#import <Foundation/Foundation.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <errno.h>
#include <dlfcn.h>
#if defined(__arm64__)
#include <mach/mach.h>
#include <sys/mman.h>
#include <libkern/OSCacheControl.h>
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif
#endif

static BOOL DEShouldDisable(const char *domain, const char *feature) {
    return strcmp(domain, "SwiftUI") == 0 && strcmp(feature, "Solarium") == 0;
}

#pragma mark - Inline hook of _os_feature_enabled_impl (+ simple variant)

#if defined(__arm64__)

typedef bool (*de_feat_fn)(const char *, const char *);
typedef bool (*de_simple_fn)(const char *, const char *, bool);
static de_feat_fn   gReal       = NULL;  // trampoline → original 2-arg impl
static de_simple_fn gRealSimple = NULL;  // trampoline → original 3-arg simple impl

static bool de_feat_hook(const char *domain, const char *feature) {
    if (DEShouldDisable(domain, feature)) return false;
    return gReal ? gReal(domain, feature) : false;
}
static bool de_simple_hook(const char *domain, const char *feature, bool def) {
    if (DEShouldDisable(domain, feature)) return false;
    return gRealSimple ? gRealSimple(domain, feature, def) : def;
}

// Reject PC-relative instructions we can't safely relocate into the trampoline.
static BOOL de_instr_pcrel(uint32_t op) {
    if ((op & 0x1F000000) == 0x10000000) return YES; // ADR / ADRP
    if ((op & 0x7C000000) == 0x14000000) return YES; // B / BL
    if ((op & 0xFF000010) == 0x54000000) return YES; // B.cond
    if ((op & 0x7E000000) == 0x34000000) return YES; // CBZ / CBNZ
    if ((op & 0x7E000000) == 0x36000000) return YES; // TBZ / TBNZ
    if ((op & 0x3B000000) == 0x18000000) return YES; // LDR/LDRSW/PRFM (literal)
    return NO;
}

static void *de_raw(void *p) {
#if __has_feature(ptrauth_calls)
    return ptrauth_strip(p, ptrauth_key_function_pointer);
#else
    return p;
#endif
}

// Inline-patch one symbol's prologue to branch to hookfn; store a callable
// trampoline to the original in *outTramp. Returns YES on success.
static BOOL de_patch(const char *symname, void *hookfn, void **outTramp) {
    void *sym = dlsym(RTLD_DEFAULT, symname);
    if (!sym) return NO;
    uint32_t *code = (uint32_t *)de_raw(sym);

    for (int i = 0; i < 4; i++) {
        if (de_instr_pcrel(code[i])) {
            NSLog(@"[Desolarium] %s prologue word %d (0x%08x) PC-relative — bailing", symname, i, code[i]);
            return NO;
        }
    }

    size_t tsz = 16 + 8 + 8;  // [4 stolen instrs][LDR x16,#8][BR x16][.quad target+16]
    void *tramp = mmap(NULL, tsz, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (tramp == MAP_FAILED) { NSLog(@"[Desolarium] %s tramp mmap failed", symname); return NO; }
    memcpy(tramp, code, 16);
    uint32_t *t = (uint32_t *)((uint8_t *)tramp + 16);
    t[0] = 0x58000050;                                   // LDR x16, #8
    t[1] = 0xD61F0200;                                   // BR  x16
    *(uint64_t *)(t + 2) = (uint64_t)((uint8_t *)code + 16);
    if (mprotect(tramp, tsz, PROT_READ | PROT_EXEC) != 0) {
        NSLog(@"[Desolarium] %s tramp mprotect failed (errno %d)", symname, errno);
        munmap(tramp, tsz); return NO;
    }
    sys_icache_invalidate(tramp, tsz);
#if __has_feature(ptrauth_calls)
    *outTramp = ptrauth_sign_unauthenticated(tramp, ptrauth_key_function_pointer, 0);
#else
    *outTramp = tramp;
#endif

    uint32_t patch[4];
    patch[0] = 0x58000050;
    patch[1] = 0xD61F0200;
    *(uint64_t *)(patch + 2) = (uint64_t)de_raw(hookfn);

    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)code, 16, false,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        NSLog(@"[Desolarium] %s vm_protect RW failed (%d)", symname, kr);
        munmap(tramp, tsz); *outTramp = NULL; return NO;
    }
    memcpy(code, patch, 16);
    vm_protect(mach_task_self(), (vm_address_t)code, 16, false, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(code, 16);
    return YES;
}

static void DEInstallInlineHook(void) {
    de_patch("_os_feature_enabled_impl",        (void *)de_feat_hook,   (void **)&gReal);
    de_patch("_os_feature_enabled_simple_impl", (void *)de_simple_hook, (void **)&gRealSimple);
}

#else
static void DEInstallInlineHook(void) {}
#endif // __arm64__

#pragma mark - Entry point

__attribute__((constructor))
static void DESetup(void) {
    // App targeting is the Ammonia whitelist's job — if we're loaded, we act.
    DEInstallInlineHook();  // before SwiftUI builds its UI / caches the flags
}
