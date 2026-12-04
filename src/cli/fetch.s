// fetch.s -- first-run guest image download.
//
// `colima start` takes no arguments because it fetches what it needs. This does
// the same, with two files rather than a disk image:
//
//   .../releases/latest/download/vmlinuz
//   .../releases/latest/download/initramfs.cpio.gz
//
// HTTPS is handled by Foundation, already linked for the VMM, so there is no TLS
// code here and no certificate store to ship. `latest/download` means the URL
// never has to know the version.

.include "sys.inc"
.include "capy.inc"

.text

// int capy_fetch_guest(void)
// Downloads whichever of the two files is missing. Returns 0 when both exist
// afterwards, -1 otherwise.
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
// Fetches one release asset to dst. Returns 0 on success.
.globl  _capy_fetch_one
.p2align 2
_capy_fetch_one:
    stp     x29, x30, [sp, #-160]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0                     // asset name
    mov     x20, x1                     // destination path, C string

    // url = base + asset into a stack buffer
    add     x0, sp, #64
    adrp    x1, L_base@PAGE
    add     x1, x1, L_base@PAGEOFF
    mov     x2, #192
    bl      _cb_strlcpy

    add     x9, sp, #64
    mov     x0, x9
    bl      _cb_strlen
    add     x9, sp, #64
    add     x0, x9, x0
    mov     x1, x19
    mov     x2, #96
    bl      _cb_strlcpy

    // NSString for the url text
    add     x0, sp, #64
    bl      _capy_nsstring
    cbz     x0, .Lone_fail
    mov     x21, x0

    // NSURL URLWithString:
    adrp    x0, L_cls_nsurl@PAGE
    add     x0, x0, L_cls_nsurl@PAGEOFF
    bl      _capy_cls
    cbz     x0, .Lone_fail
    adrp    x1, L_sel_urlwith@PAGE
    add     x1, x1, L_sel_urlwith@PAGEOFF
    mov     x2, x21
    bl      _capy_call1
    cbz     x0, .Lone_fail
    mov     x21, x0                     // NSURL

    // NSData dataWithContentsOfURL:
    adrp    x0, L_cls_nsdata@PAGE
    add     x0, x0, L_cls_nsdata@PAGEOFF
    bl      _capy_cls
    cbz     x0, .Lone_fail
    adrp    x1, L_sel_datawith@PAGE
    add     x1, x1, L_sel_datawith@PAGEOFF
    mov     x2, x21
    bl      _capy_call1
    cbz     x0, .Lone_fail
    mov     x21, x0                     // NSData

    // [data writeToFile:path atomically:YES]
    mov     x0, x20
    bl      _capy_nsstring
    cbz     x0, .Lone_fail
    mov     x2, x0
    mov     x3, #1
    mov     x0, x21
    adrp    x1, L_sel_write@PAGE
    add     x1, x1, L_sel_write@PAGEOFF
    bl      _capy_call2
    cbz     w0, .Lone_fail

    mov     w0, #0
    b       9f

.Lone_fail:
    mov     w0, #-1

9:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #160
    ret

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_base:             .asciz "https://github.com/NezhaCyber/capybara/releases/latest/download/"
L_asset_kernel:     .asciz "vmlinuz"
L_asset_initrd:     .asciz "initramfs.cpio.gz"
L_cls_nsurl:        .asciz "NSURL"
L_cls_nsdata:       .asciz "NSData"
L_sel_urlwith:      .asciz "URLWithString:"
L_sel_datawith:     .asciz "dataWithContentsOfURL:"
L_sel_write:        .asciz "writeToFile:atomically:"
