// proc.s -- facts the daemon reports about itself.
//
// task_info(TASK_BASIC_INFO_64) gives the current and peak resident size of
// this process without shelling out to ps, which the daemon cannot do while it
// is the thing being measured.
//
//   struct task_basic_info_64
//     mach_vm_size_t virtual_size        +0
//     mach_vm_size_t resident_size       +8
//     mach_vm_size_t resident_size_max  +16
//     ...                               +24

.include "sys.inc"
.include "capy.inc"

.equ TASK_BASIC_INFO_64, 5
.equ INFO_WORDS,         32             // natural_t units, larger than needed

.text

// int capy_mem_stats(void)
// Fills _capy_rss and _capy_rss_peak with bytes. Returns 0 on success, -1 when
// the kernel call fails, in which case both stay zero rather than showing a
// number that was never measured.
.globl  _capy_mem_stats
.p2align 2
_capy_mem_stats:
    stp     x29, x30, [sp, #-256]!
    mov     x29, sp

    mov     w9, #INFO_WORDS
    str     w9, [sp, #16]               // task_info_outCnt

    // mach_task_self() reads a global owned by libSystem, so the address comes
    // through the GOT rather than adrp
    adrp    x9, _mach_task_self_@GOTPAGE
    ldr     x9, [x9, _mach_task_self_@GOTPAGEOFF]
    ldr     w0, [x9]

    mov     w1, #TASK_BASIC_INFO_64
    add     x2, sp, #32                 // task_info_out
    add     x3, sp, #16                 // &count
    bl      _task_info
    cbnz    w0, .Lmem_fail

    adrp    x10, _capy_rss@PAGE
    add     x10, x10, _capy_rss@PAGEOFF
    ldr     x9, [sp, #40]               // resident_size
    str     x9, [x10]

    // resident_size_max is reported as zero on macOS. getrusage's ru_maxrss is
    // the peak resident size in bytes, so that is where the peak comes from.
    mov     w0, #0                      // RUSAGE_SELF
    add     x1, sp, #96                 // 144-byte struct rusage, 96..240
    bl      _getrusage
    cbnz    w0, 1f

    adrp    x10, _capy_rss_peak@PAGE
    add     x10, x10, _capy_rss_peak@PAGEOFF
    ldr     x9, [sp, #128]              // ru_maxrss, offset 32 in struct rusage
    str     x9, [x10]

1:
    mov     w0, #0
    b       9f

.Lmem_fail:
    adrp    x10, _capy_rss@PAGE
    add     x10, x10, _capy_rss@PAGEOFF
    str     xzr, [x10]
    adrp    x10, _capy_rss_peak@PAGE
    add     x10, x10, _capy_rss_peak@PAGEOFF
    str     xzr, [x10]
    mov     w0, #-1

9:  ldp     x29, x30, [sp], #256
    ret

// int capy_uptime(void)
// Seconds since capy_daemon_run() started the clock.
.globl  _capy_uptime
.p2align 2
_capy_uptime:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    mov     w0, #6                      // CLOCK_MONOTONIC
    add     x1, sp, #16
    bl      _clock_gettime

    ldr     x9, [sp, #16]
    adrp    x10, _capy_started@PAGE
    add     x10, x10, _capy_started@PAGEOFF
    ldr     x10, [x10]
    subs    x0, x9, x10
    b.hs    9f
    mov     x0, #0                      // clock went backwards, do not report it
9:  ldp     x29, x30, [sp], #32
    ret

// void capy_mark_started(void)
.globl  _capy_mark_started
.p2align 2
_capy_mark_started:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    mov     w0, #6
    add     x1, sp, #16
    bl      _clock_gettime
    ldr     x9, [sp, #16]
    adrp    x10, _capy_started@PAGE
    add     x10, x10, _capy_started@PAGEOFF
    str     x9, [x10]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
.bss
.p2align 3
.globl  _capy_rss
_capy_rss:          .space 8
.globl  _capy_rss_peak
_capy_rss_peak:     .space 8
.globl  _capy_started
_capy_started:      .space 8
