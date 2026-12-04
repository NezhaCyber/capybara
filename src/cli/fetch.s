// fetch.s -- first-run guest image download.
//
// `colima start` takes no arguments because it fetches what it needs. This does
// the same, with two files rather than a disk image:
//
//   .../releases/latest/download/vmlinuz
//   .../releases/latest/download/initramfs.cpio.gz
//
// The download runs BEFORE the daemon forks, so it must not touch Objective-C.
// Getting this wrong is not theoretical: doing the fetch with NSData started
// Foundation's threads, and the fork that follows crashed the child with
//
//   +[NSFileHandle initialize] may have been in progress in another thread
//   when fork() was called
//
// Shelling out to curl keeps the process single-threaded until the fork, which
// is the one property the daemon depends on. CAPYBARA_GUEST_URL overrides the
// base, which is how the test suite exercises this path without a network.

.include "sys.inc"
.include "capy.inc"

.text

// int capy_fetch_guest(void)
// Returns 0 when both files exist afterwards, -1 otherwise.
.globl  _capy_fetch_guest
.p2align 2
_capy_fetch_guest:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x0, L_asset_kernel@PAGE
    add     x0, x0, L_asset_kernel@PAGEOFF
    adrp    x1, _capy_kernel_path@PAGE
    add     x1, x1, _capy_kernel_path@PAGEOFF
    bl      _capy_fetch_one
    cbnz    w0, .Lfetch_fail

    adrp    x0, L_asset_initrd@PAGE
    add     x0, x0, L_asset_initrd@PAGEOFF
    adrp    x1, _capy_initrd_path@PAGE
    add     x1, x1, _capy_initrd_path@PAGEOFF
    bl      _capy_fetch_one
    cbnz    w0, .Lfetch_fail

    mov     w0, #0
    b       9f

.Lfetch_fail:
    mov     w0, #-1

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// int capy_fetch_one(const char *asset /x0/, const char *dst /x1/)
// curl -fsSL -o "<dst>" "<base><asset>", then confirm the file is there.
.globl  _capy_fetch_one
.p2align 2
_capy_fetch_one:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    sub     sp, sp, #704                // 608-byte command buffer
    stp     x19, x20, [sp, #16]

    mov     x19, x0                     // asset
    mov     x20, x1                     // destination

    // command buffer at sp+32, 608 bytes
    add     x0, sp, #32
    adrp    x1, L_cmd_head@PAGE
    add     x1, x1, L_cmd_head@PAGEOFF
    mov     x2, #608
    bl      _cb_strlcpy

    add     x0, sp, #32
    mov     x2, #608
    mov     x1, x20
    bl      _st_append

    add     x0, sp, #32
    mov     x2, #608
    adrp    x1, L_cmd_mid@PAGE
    add     x1, x1, L_cmd_mid@PAGEOFF
    bl      _st_append

    // base: CAPYBARA_GUEST_URL when set, the release URL otherwise
    adrp    x0, L_env_base@PAGE
    add     x0, x0, L_env_base@PAGEOFF
    bl      _getenv
    cbz     x0, 1f
    mov     x1, x0
    b       2f
1:  adrp    x1, L_base@PAGE
    add     x1, x1, L_base@PAGEOFF
2:  add     x0, sp, #32
    mov     x2, #608
    bl      _st_append

    add     x0, sp, #32
    mov     x2, #608
    mov     x1, x19
    bl      _st_append

    add     x0, sp, #32
    mov     x2, #608
    adrp    x1, L_cmd_tail@PAGE
    add     x1, x1, L_cmd_tail@PAGEOFF
    bl      _st_append

    add     x0, sp, #32
    bl      _system
    cbnz    w0, .Lone_fail

    // curl exits 0 but a mirror can still hand back nothing useful
    mov     x0, x20
    mov     w1, #R_OK
    bl      _access
    cbnz    w0, .Lone_fail

    mov     w0, #0
    b       9f

.Lone_fail:
    mov     w0, #-1

9:  ldp     x19, x20, [sp, #16]
    add     sp, sp, #704
    ldp     x29, x30, [sp], #16
    ret

// size_t st_append(char *buf /x0/, const char *s /x1/, size_t cap /x2/)
// strlcpy at the current end of buf.
.p2align 2
_st_append:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     x19, x0
    mov     x20, x2
    mov     x21, x1                     // survives the strlen call

    mov     x0, x19
    bl      _cb_strlen
    subs    x10, x20, x0
    b.ls    9f                          // no room left, refuse to overflow

    add     x0, x19, x0
    mov     x1, x21
    mov     x2, x10
    bl      _cb_strlcpy

9:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_cmd_head:     .asciz "/usr/bin/curl -fsSL -o \""
L_cmd_mid:      .asciz "\" \""
L_cmd_tail:     .asciz "\""
L_base:         .asciz "https://github.com/NezhaCyber/capybara/releases/latest/download/"
L_asset_kernel: .asciz "vmlinuz"
L_asset_initrd: .asciz "initramfs.cpio.gz"
L_env_base:     .asciz "CAPYBARA_GUEST_URL"
