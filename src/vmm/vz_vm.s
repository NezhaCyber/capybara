// vz_vm.s -- Virtualization.framework, driven from assembly.
//
// The configuration is built one message at a time: allocate the config object,
// give it a boot loader, the devices Capybara needs, then hand it to
// VZVirtualMachine on its own serial dispatch queue. Nothing here blocks; the
// start call returns immediately and the state word is updated by the
// completion block when the guest either comes up or refuses to.
//
// Two kinds of ObjC block are used:
//
//   * the VM start handler, a single global block that only reads its NSError
//   * one block per proxy slot, so the vsock completion knows which connection
//     it belongs to
//
// Both are static globals rather than stack blocks. A global block is never
// copied, which is exactly what we want: the block literal lives in .bss for
// the lifetime of the process and the runtime just hands the pointer back.
// The slot is recovered from the block's own address, so no captured context
// and no _Block_copy are involved.
//
//   struct Block_layout (arm64)   isa 0, flags 8, reserved 12, invoke 16,
//                                 descriptor 24                      32 bytes
//   struct Block_descriptor       reserved 0, size 8, copy 16, dispose 24
//
// flags carries BLOCK_IS_GLOBAL, the one bit the runtime checks to decide the
// block needs no copying.

.include "sys.inc"
.include "capy.inc"

.equ BLOCK_IS_GLOBAL,   0x10000000
.equ BLOCK_SIZE,        32
.equ BLK_ISA,           0
.equ BLK_FLAGS,         8
.equ BLK_RESERVED,      12
.equ BLK_INVOKE,        16
.equ BLK_DESC,          24

.equ DSC_RESERVED,      0
.equ DSC_SIZE,          8
.equ DSC_COPY,          16
.equ DSC_DISPOSE,       24

.equ CAPY_CMDLINE_MAX, (CAPY_HOME_MAX + 128)

.equ C_CLIENT,          0
.equ C_VSOCK,           4
.equ C_STATE,           8
.equ C_FLAGS,           12
.equ CS_DEAD,           3
.equ CS_CONNECTING,     1
.equ C_RETRIES,         40              // see the slot layout in net/proxy.s
.equ F_CONN_PEND,       0x40            // connectToPort in flight (C_FLAGS)

.text

// int capy_vz_supported(void)
// +[VZVirtualMachine isSupported]. 0 when the framework is missing, the CPU is
// not Apple Silicon, or the process lacks what it needs to virtualise.
.globl  _capy_vz_supported
.p2align 2
_capy_vz_supported:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp

    adrp    x0, L_cls_vm@PAGE
    add     x0, x0, L_cls_vm@PAGEOFF
    bl      _objc_getClass
    cbz     x0, 9f

    adrp    x1, L_sel_supported@PAGE
    add     x1, x1, L_sel_supported@PAGEOFF
    bl      _capy_bool_msg
    b       8f

9:  mov     w0, #0
8:  ldp     x29, x30, [sp], #16
    ret

// void capy_exceptions_install(void)
// Virtualization.framework raises NSException for inputs it will not even
// return an NSError for, and an uncaught raise ends the process on a trap with
// nothing in the log. The handler below turns that into a line naming the
// reason before the process goes down.
.globl  _capy_exceptions_install
.p2align 2
_capy_exceptions_install:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    adrp    x0, _capy_on_uncaught@PAGE
    add     x0, x0, _capy_on_uncaught@PAGEOFF
    bl      _NSSetUncaughtExceptionHandler
    ldp     x29, x30, [sp], #16
    ret

// void capy_on_uncaught(id exception /x0/)
// No allocation, no ObjC beyond reading -reason, then out.
.globl  _capy_on_uncaught
.p2align 2
_capy_on_uncaught:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    adrp    x0, L_uncaught@PAGE
    add     x0, x0, L_uncaught@PAGEOFF
    bl      _cb_note

    cbz     x19, 9f
    adrp    x1, L_sel_reason@PAGE
    add     x1, x1, L_sel_reason@PAGEOFF
    bl      _capy_call0
    cbz     x0, 9f
    adrp    x1, L_sel_utf8out@PAGE
    add     x1, x1, L_sel_utf8out@PAGEOFF
    bl      _capy_call0
    cbz     x0, 9f
    bl      _cb_line

9:  mov     w0, #EXIT_FAILURE
    bl      _exit
    brk     #0


// void capy_append(char *dst /x0/, const char *suffix /x1/, size_t cap /x2/)
// dst = dst + suffix, clamped. Small enough not to earn a place in sys/mem.
.p2align 2
_capy_append:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp

    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0
    mov     x20, x1
    mov     x21, x2

    bl      _cb_strlen
    mov     x22, x0                     // current length
    cmp     x22, x21
    b.hs    9f
    add     x0, x19, x22
    sub     x2, x21, x22
    mov     x1, x20
    bl      _cb_strlcpy
9:  ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// void capy_blocks_init(void)
// Fills in the static block literals. Idempotent; the VMM calls it before it
// touches any device.
.globl  _capy_blocks_init
.p2align 2
_capy_blocks_init:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    // imported data symbol: the address lives in the GOT, adrp alone cannot
    // reach across the dylib boundary
    adrp    x21, __NSConcreteGlobalBlock@GOTPAGE
    ldr     x21, [x21, __NSConcreteGlobalBlock@GOTPAGEOFF]

    mov     x19, #0
1:  cmp     x19, #CAPY_POOL_CONNS
    b.hs    2f

    lsl     x20, x19, #5

    // connect starter for this slot
    adrp    x0, _capy_connect_blocks@PAGE
    add     x0, x0, _capy_connect_blocks@PAGEOFF
    add     x0, x0, x20
    adrp    x1, _capy_on_connect_start@PAGE
    add     x1, x1, _capy_on_connect_start@PAGEOFF
    adrp    x2, _capy_connect_desc@PAGE
    add     x2, x2, _capy_connect_desc@PAGEOFF
    add     x2, x2, x20
    mov     w3, #BLOCK_SIZE
    bl      _capy_init_block

    adrp    x9, _capy_blocks@PAGE
    add     x9, x9, _capy_blocks@PAGEOFF
    add     x10, x9, x20

    str     x21, [x10, #BLK_ISA]
    mov     w9, #BLOCK_IS_GLOBAL
    str     w9, [x10, #BLK_FLAGS]
    str     wzr, [x10, #BLK_RESERVED]

    adrp    x9, _capy_on_vsock_connect@PAGE
    add     x9, x9, _capy_on_vsock_connect@PAGEOFF
    str     x9, [x10, #BLK_INVOKE]

    adrp    x9, _capy_block_desc@PAGE
    add     x9, x9, _capy_block_desc@PAGEOFF
    add     x11, x9, x20
    str     x11, [x10, #BLK_DESC]

    str     xzr, [x11, #DSC_RESERVED]
    mov     x12, #BLOCK_SIZE
    str     x12, [x11, #DSC_SIZE]
    str     xzr, [x11, #DSC_COPY]
    str     xzr, [x11, #DSC_DISPOSE]

    add     x19, x19, #1
    b       1b

2:  // queue-bounced call blocks: start, stop
    adrp    x0, _capy_block_starter@PAGE
    add     x0, x0, _capy_block_starter@PAGEOFF
    adrp    x1, _capy_on_start_vm@PAGE
    add     x1, x1, _capy_on_start_vm@PAGEOFF
    adrp    x2, _capy_block_starter_desc@PAGE
    add     x2, x2, _capy_block_starter_desc@PAGEOFF
    mov     w3, #BLOCK_SIZE
    bl      _capy_init_block

    adrp    x0, _capy_block_stopper@PAGE
    add     x0, x0, _capy_block_stopper@PAGEOFF
    adrp    x1, _capy_on_stop_vm@PAGE
    add     x1, x1, _capy_on_stop_vm@PAGEOFF
    adrp    x2, _capy_block_stopper_desc@PAGE
    add     x2, x2, _capy_block_stopper_desc@PAGEOFF
    mov     w3, #BLOCK_SIZE
    bl      _capy_init_block

    // the single VM start block
    adrp    x10, _capy_block_vmstart@PAGE
    add     x10, x10, _capy_block_vmstart@PAGEOFF
    str     x21, [x10, #BLK_ISA]
    mov     w9, #BLOCK_IS_GLOBAL
    str     w9, [x10, #BLK_FLAGS]
    str     wzr, [x10, #BLK_RESERVED]
    adrp    x9, _capy_on_vm_start@PAGE
    add     x9, x9, _capy_on_vm_start@PAGEOFF
    str     x9, [x10, #BLK_INVOKE]
    adrp    x9, _capy_block_desc_vm@PAGE
    add     x9, x9, _capy_block_desc_vm@PAGEOFF
    str     x9, [x10, #BLK_DESC]

    str     xzr, [x9, #DSC_RESERVED]
    mov     x12, #BLOCK_SIZE
    str     x12, [x9, #DSC_SIZE]
    str     xzr, [x9, #DSC_COPY]
    str     xzr, [x9, #DSC_DISPOSE]

    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// int capy_vz_start(void)
// Builds the configuration and starts the guest. Returns 0 when the machine
// object accepted the configuration, -1 otherwise; the outcome of the boot
// itself arrives later, in _capy_on_vm_start.
.globl  _capy_vz_start
.p2align 2
_capy_vz_start:
    stp     x29, x30, [sp, #-160]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    mov     w10, #VM_STATE_STARTING
    str     w10, [x9]

    bl      _capy_blocks_init
    bl      _capy_exceptions_install

    bl      _capy_vz_supported
    cbz     w0, .Lvz_unsupported

    // configuration
    adrp    x0, L_cls_cfg@PAGE
    add     x0, x0, L_cls_cfg@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    mov     x19, x0                     // cfg

    adrp    x9, _capy_cpu_count@PAGE
    add     x9, x9, _capy_cpu_count@PAGEOFF
    ldr     w2, [x9]
    mov     x0, x19
    adrp    x1, L_sel_cpus@PAGE
    add     x1, x1, L_sel_cpus@PAGEOFF
    bl      _capy_call_u64

    adrp    x9, _capy_mem_mb@PAGE
    add     x9, x9, _capy_mem_mb@PAGEOFF
    ldr     w2, [x9]
    lsl     x2, x2, #20                 // MiB -> bytes, 64-bit property
    mov     x0, x19
    adrp    x1, L_sel_mem@PAGE
    add     x1, x1, L_sel_mem@PAGEOFF
    bl      _capy_call_u64

    // boot loader
    adrp    x0, _capy_kernel_path@PAGE
    add     x0, x0, _capy_kernel_path@PAGEOFF
    bl      _capy_nsurl_file
    cbz     x0, .Lvz_nomem
    mov     x20, x0                     // kernel url

    adrp    x0, L_cls_boot@PAGE
    add     x0, x0, L_cls_boot@PAGEOFF
    adrp    x1, L_sel_boot_init@PAGE
    add     x1, x1, L_sel_boot_init@PAGEOFF
    mov     x2, x20
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x20, x0                     // boot loader

    // the guest mounts the host home at capyhome=<path>, so bind mounts in a
    // compose file resolve to the same absolute path inside the VM
    adrp    x0, _capy_cmdline_buf@PAGE
    add     x0, x0, _capy_cmdline_buf@PAGEOFF
    adrp    x1, L_cmdline@PAGE
    add     x1, x1, L_cmdline@PAGEOFF
    mov     x2, #CAPY_CMDLINE_MAX
    bl      _cb_strlcpy

    adrp    x0, _capy_cmdline_buf@PAGE
    add     x0, x0, _capy_cmdline_buf@PAGEOFF
    adrp    x1, L_capyhome_prefix@PAGE
    add     x1, x1, L_capyhome_prefix@PAGEOFF
    mov     x2, #CAPY_CMDLINE_MAX
    bl      _capy_append

    adrp    x0, _capy_cmdline_buf@PAGE
    add     x0, x0, _capy_cmdline_buf@PAGEOFF
    adrp    x1, _capy_user_home@PAGE
    add     x1, x1, _capy_user_home@PAGEOFF
    mov     x2, #CAPY_CMDLINE_MAX
    bl      _capy_append

    adrp    x0, _capy_cmdline_buf@PAGE
    add     x0, x0, _capy_cmdline_buf@PAGEOFF
    bl      _capy_nsstring
    mov     x2, x0
    mov     x0, x20
    adrp    x1, L_sel_cmdline@PAGE
    add     x1, x1, L_sel_cmdline@PAGEOFF
    bl      _capy_call1

    // initramfs is optional: a guest with a built-in initrd needs no file
    adrp    x9, _capy_initrd_path@PAGE
    add     x9, x9, _capy_initrd_path@PAGEOFF
    mov     x0, x9
    mov     w1, #R_OK
    bl      _access
    cbnz    w0, 1f

    adrp    x0, _capy_initrd_path@PAGE
    add     x0, x0, _capy_initrd_path@PAGEOFF
    bl      _capy_nsurl_file
    cbz     x0, 1f
    mov     x2, x0
    mov     x0, x20
    adrp    x1, L_sel_ramdisk@PAGE
    add     x1, x1, L_sel_ramdisk@PAGEOFF
    bl      _capy_call1

1:  mov     x0, x19
    adrp    x1, L_sel_setboot@PAGE
    add     x1, x1, L_sel_setboot@PAGEOFF
    mov     x2, x20
    bl      _capy_call1

    // entropy
    adrp    x0, L_cls_entropy@PAGE
    add     x0, x0, L_cls_entropy@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    bl      _capy_nsarray1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setentropy@PAGE
    add     x1, x1, L_sel_setentropy@PAGEOFF
    bl      _capy_call1

    // console on stdout
    adrp    x0, L_cls_serial@PAGE
    add     x0, x0, L_cls_serial@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    mov     x21, x0                     // serial config

    adrp    x0, L_cls_fh@PAGE
    add     x0, x0, L_cls_fh@PAGEOFF
    adrp    x1, L_sel_out@PAGE
    add     x1, x1, L_sel_out@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, 2f
    mov     x22, x0                     // NSFileHandle for stdout

    adrp    x0, L_cls_attach@PAGE
    add     x0, x0, L_cls_attach@PAGEOFF
    adrp    x1, L_sel_alloc@PAGE
    add     x1, x1, L_sel_alloc@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, 2f
    adrp    x1, L_sel_serialinit@PAGE
    add     x1, x1, L_sel_serialinit@PAGEOFF
    mov     x2, #0
    mov     x3, x22
    bl      _capy_call2
    mov     x2, x0
    mov     x0, x21
    adrp    x1, L_sel_setattach@PAGE
    add     x1, x1, L_sel_setattach@PAGEOFF
    bl      _capy_call1

2:  mov     x0, x21
    bl      _capy_nsarray1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setserial@PAGE
    add     x1, x1, L_sel_setserial@PAGEOFF
    bl      _capy_call1

    // virtiofs
    adrp    x0, _capy_dir@PAGE
    add     x0, x0, _capy_dir@PAGEOFF
    bl      _capy_nsurl_file
    cbz     x0, .Lvz_nomem
    mov     x22, x0                     // NSURL for the shared directory
    adrp    x0, L_cls_shared@PAGE
    add     x0, x0, L_cls_shared@PAGEOFF
    adrp    x1, L_sel_alloc@PAGE
    add     x1, x1, L_sel_alloc@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, .Lvz_nomem
    adrp    x1, L_sel_shared_init@PAGE
    add     x1, x1, L_sel_shared_init@PAGEOFF
    mov     x2, x22
    mov     x3, #0                      // read-write share
    bl      _capy_call2
    cbz     x0, .Lvz_nomem
    mov     x2, x0
    adrp    x0, L_cls_single@PAGE
    add     x0, x0, L_cls_single@PAGEOFF
    adrp    x1, L_sel_single_init@PAGE
    add     x1, x1, L_sel_single_init@PAGEOFF
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x22, x0                     // VZSingleDirectoryShare

    adrp    x0, L_tag_str@PAGE
    add     x0, x0, L_tag_str@PAGEOFF
    bl      _capy_nsstring
    mov     x2, x0
    adrp    x0, L_cls_fs@PAGE
    add     x0, x0, L_cls_fs@PAGEOFF
    adrp    x1, L_sel_fs_init@PAGE
    add     x1, x1, L_sel_fs_init@PAGEOFF
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x23, x0

    mov     x0, x23
    adrp    x1, L_sel_setshare@PAGE
    add     x1, x1, L_sel_setshare@PAGEOFF
    mov     x2, x22
    bl      _capy_call1

    // second share: the host home at the same absolute path
    adrp    x0, _capy_user_home@PAGE
    add     x0, x0, _capy_user_home@PAGEOFF
    bl      _capy_nsurl_file
    cbz     x0, .Lvz_nomem
    mov     x22, x0

    adrp    x0, L_cls_shared@PAGE
    add     x0, x0, L_cls_shared@PAGEOFF
    adrp    x1, L_sel_alloc@PAGE
    add     x1, x1, L_sel_alloc@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, .Lvz_nomem
    mov     x24, x0
    mov     x0, x24
    adrp    x1, L_sel_shared_init@PAGE
    add     x1, x1, L_sel_shared_init@PAGEOFF
    mov     x2, x22
    mov     x3, #0
    bl      _capy_call2
    cbz     x0, .Lvz_nomem
    mov     x2, x0
    adrp    x0, L_cls_single@PAGE
    add     x0, x0, L_cls_single@PAGEOFF
    adrp    x1, L_sel_single_init@PAGE
    add     x1, x1, L_sel_single_init@PAGEOFF
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x22, x0

    adrp    x0, L_tag_home@PAGE
    add     x0, x0, L_tag_home@PAGEOFF
    bl      _capy_nsstring
    mov     x2, x0
    adrp    x0, L_cls_fs@PAGE
    add     x0, x0, L_cls_fs@PAGEOFF
    adrp    x1, L_sel_fs_init@PAGE
    add     x1, x1, L_sel_fs_init@PAGEOFF
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x24, x0

    mov     x0, x24
    adrp    x1, L_sel_setshare@PAGE
    add     x1, x1, L_sel_setshare@PAGEOFF
    mov     x2, x22
    bl      _capy_call1

    mov     x0, x23
    bl      _capy_nsarray1
    adrp    x1, L_sel_addobj@PAGE
    add     x1, x1, L_sel_addobj@PAGEOFF
    mov     x2, x24
    bl      _capy_call1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setdirs@PAGE
    add     x1, x1, L_sel_setdirs@PAGEOFF
    bl      _capy_call1

    // vsock
    adrp    x0, L_cls_sockcfg@PAGE
    add     x0, x0, L_cls_sockcfg@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    bl      _capy_nsarray1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setsockets@PAGE
    add     x1, x1, L_sel_setsockets@PAGEOFF
    bl      _capy_call1

    // network: NAT, so the guest gets DHCP and a route to a registry with no
    // host-side setup and no bridged interface to configure. Without this the
    // guest sees only lo, and no image can ever be pulled.
    adrp    x0, L_cls_nat@PAGE
    add     x0, x0, L_cls_nat@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    mov     x22, x0

    adrp    x0, L_cls_netcfg@PAGE
    add     x0, x0, L_cls_netcfg@PAGEOFF
    bl      _capy_alloc_init
    cbz     x0, .Lvz_nomem
    mov     x23, x0

    mov     x0, x23
    adrp    x1, L_sel_setattach@PAGE
    add     x1, x1, L_sel_setattach@PAGEOFF
    mov     x2, x22
    bl      _capy_call1

    mov     x0, x23
    bl      _capy_nsarray1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setnet@PAGE
    add     x1, x1, L_sel_setnet@PAGEOFF
    bl      _capy_call1

    // storage: a sparse raw image on the host, so the engine's data does not
    // compete with guest RAM. dd creates the sparse file on first start.
    adrp    x0, L_disk_setup@PAGE
    add     x0, x0, L_disk_setup@PAGEOFF
    bl      _system

    adrp    x0, _capy_disk_path@PAGE
    add     x0, x0, _capy_disk_path@PAGEOFF
    bl      _capy_nsurl_file
    cbz     x0, .Lvz_nomem
    mov     x22, x0

    adrp    x0, L_cls_diskatt@PAGE
    add     x0, x0, L_cls_diskatt@PAGEOFF
    adrp    x1, L_sel_alloc@PAGE
    add     x1, x1, L_sel_alloc@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, .Lvz_nomem
    mov     x23, x0

    str     xzr, [sp, #88]
    mov     x0, x23
    adrp    x1, L_sel_diskinit@PAGE
    add     x1, x1, L_sel_diskinit@PAGEOFF
    mov     x2, x22
    mov     w3, #0                      // read-write
    add     x4, sp, #88
    bl      _capy_call3
    cbz     x0, .Lvz_nomem
    mov     x22, x0                     // attachment

    adrp    x0, L_cls_block@PAGE
    add     x0, x0, L_cls_block@PAGEOFF
    adrp    x1, L_sel_blockinit@PAGE
    add     x1, x1, L_sel_blockinit@PAGEOFF
    mov     x2, x22
    bl      _capy_alloc_init1
    cbz     x0, .Lvz_nomem
    mov     x23, x0                     // block device configuration

    mov     x0, x23
    bl      _capy_nsarray1
    mov     x2, x0
    mov     x0, x19
    adrp    x1, L_sel_setstorage@PAGE
    add     x1, x1, L_sel_setstorage@PAGEOFF
    bl      _capy_call1

    // validate
    str     xzr, [sp, #80]
    mov     x0, x19
    adrp    x1, L_sel_validate@PAGE
    add     x1, x1, L_sel_validate@PAGEOFF
    add     x2, sp, #80
    bl      _capy_call1
    cbz     w0, .Lvz_invalid

    // machine
    adrp    x0, L_queue_label@PAGE
    add     x0, x0, L_queue_label@PAGEOFF
    mov     x1, #0                      // no attributes: serial queue
    bl      _dispatch_queue_create
    cbz     x0, .Lvz_nomem
    mov     x21, x0
    adrp    x9, _capy_vm_queue@PAGE
    add     x9, x9, _capy_vm_queue@PAGEOFF
    str     x21, [x9]

    adrp    x0, L_cls_vm@PAGE
    add     x0, x0, L_cls_vm@PAGEOFF
    adrp    x1, L_sel_alloc@PAGE
    add     x1, x1, L_sel_alloc@PAGEOFF
    bl      _capy_cls_msg0
    cbz     x0, .Lvz_nomem
    adrp    x1, L_sel_vminit@PAGE
    add     x1, x1, L_sel_vminit@PAGEOFF
    mov     x2, x19
    mov     x3, x21
    bl      _capy_call2
    cbz     x0, .Lvz_nomem
    mov     x21, x0
    adrp    x9, _capy_vm@PAGE
    add     x9, x9, _capy_vm@PAGEOFF
    str     x21, [x9]

    // first socket device is the virtio-vsock one
    mov     x0, x21
    adrp    x1, L_sel_sockdevs@PAGE
    add     x1, x1, L_sel_sockdevs@PAGEOFF
    bl      _capy_call0
    cbz     x0, .Lvz_nomem
    adrp    x1, L_sel_objat@PAGE
    add     x1, x1, L_sel_objat@PAGEOFF
    mov     x2, #0
    bl      _capy_call_u64
    adrp    x9, _capy_vsock_dev@PAGE
    add     x9, x9, _capy_vsock_dev@PAGEOFF
    str     x0, [x9]

    // start
    adrp    x0, _capy_vm_queue@PAGE
    add     x0, x0, _capy_vm_queue@PAGEOFF
    ldr     x0, [x0]
    adrp    x1, _capy_block_starter@PAGE
    add     x1, x1, _capy_block_starter@PAGEOFF
    bl      _dispatch_async

    mov     w0, #0
    b       .Lvz_exit

.Lvz_unsupported:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    mov     w10, #VM_STATE_FAILED
    str     w10, [x9]
    adrp    x9, _capy_vm_error@PAGE
    add     x9, x9, _capy_vm_error@PAGEOFF
    mov     w10, #1
    str     w10, [x9]
    adrp    x0, L_err_unsupported@PAGE
    add     x0, x0, L_err_unsupported@PAGEOFF
    bl      _cb_fatal
    b       .Lvz_fail

.Lvz_nomem:
    adrp    x0, L_err_alloc@PAGE
    add     x0, x0, L_err_alloc@PAGEOFF
    bl      _cb_fatal
    b       .Lvz_fail

.Lvz_invalid:
    ldr     x0, [sp, #80]
    bl      _capy_nserr_desc
    cbz     x0, 1f
    bl      _cb_note
    b       2f
1:  adrp    x0, L_err_invalid@PAGE
    add     x0, x0, L_err_invalid@PAGEOFF
    bl      _cb_fatal
2:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    mov     w10, #VM_STATE_FAILED
    str     w10, [x9]
.Lvz_fail:
    mov     w0, #-1

.Lvz_exit:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #160
    ret

// void capy_vz_stop(void)
// Best effort. Asks the machine to stop and gives it two seconds; a guest that
// ignores the request does not hold up the daemon's exit.
.globl  _capy_vz_stop
.p2align 2
_capy_vz_stop:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x9, _capy_vm@PAGE
    add     x9, x9, _capy_vm@PAGEOFF
    ldr     x19, [x9]
    cbz     x19, .Lvzst_out

    // VZ raises "Invalid virtual machine state transition" when asked to stop
    // while the start completion is still pending, so let a machine that is
    // still starting settle first. It lands on RUNNING or FAILED within the
    // boot handshake; if it never does, skip the request and let process exit
    // tear the VM down rather than raise.
    mov     w20, #200                   // 200 x 5 ms
.Lvzst_settle:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]
    cmp     w10, #VM_STATE_STARTING
    b.ne    .Lvzst_ready
    mov     w0, #5000
    bl      _usleep
    subs    w20, w20, #1
    b.ne    .Lvzst_settle

.Lvzst_ready:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]
    cmp     w10, #VM_STATE_STARTING
    b.eq    .Lvzst_done                 // never settled: no request to make
    cmp     w10, #VM_STATE_FAILED
    b.eq    .Lvzst_done                 // it never ran
    cmp     w10, #VM_STATE_STOPPED
    b.eq    .Lvzst_done
    cmp     w10, #VM_STATE_STOPPING
    b.eq    .Lvzst_wait                 // already asked
    mov     w10, #VM_STATE_STOPPING
    str     w10, [x9]

    adrp    x9, _capy_vm_queue@PAGE
    add     x9, x9, _capy_vm_queue@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, .Lvzst_wait
    adrp    x1, _capy_block_stopper@PAGE
    add     x1, x1, _capy_block_stopper@PAGEOFF
    bl      _dispatch_async

.Lvzst_wait:
    // 5 ms steps, 2 s ceiling: the guest usually exits well inside that, and
    // the old 50 ms quantum was the floor on how fast `stop` could return.
    mov     w20, #400
.Lvzst_poll:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]
    cmp     w10, #VM_STATE_STOPPED
    b.eq    .Lvzst_done
    cmp     w10, #VM_STATE_FAILED
    b.eq    .Lvzst_done
    mov     w0, #5000
    bl      _usleep
    subs    w20, w20, #1
    b.ne    .Lvzst_poll

.Lvzst_done:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    mov     w10, #VM_STATE_STOPPED
    str     w10, [x9]

.Lvzst_out:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// void capy_vz_connect_vsock(int slot /w0/)
// Starts an asynchronous connection to the guest's relay port. The completion
// block fills in the other half of the proxy slot and wakes the loop.
.globl  _capy_vz_connect_vsock
.p2align 2
_capy_vz_connect_vsock:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0

    adrp    x9, _capy_vsock_dev@PAGE
    add     x9, x9, _capy_vsock_dev@PAGEOFF
    ldr     x20, [x9]
    cbz     x20, .Lvs_no_device

    lsl     x9, x19, #5
    adrp    x10, _capy_connect_blocks@PAGE
    add     x10, x10, _capy_connect_blocks@PAGEOFF
    add     x1, x10, x9                  // starter block for this slot

    adrp    x9, _capy_vm_queue@PAGE
    add     x9, x9, _capy_vm_queue@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, .Lvs_no_device
    bl      _dispatch_async

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.Lvs_no_device:
    // No vsock device means no guest. Drop the client rather than leave it
    // hanging on a slot that will never become active.
    mov     w0, w19
    bl      _capy_conn_at
    bl      _capy_proxy_close

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void capy_init_block(void *block /x0/, void *invoke /x1/,
//                      void *descriptor /x2/, uint32_t size /w3/)
// Fills a global block literal and its descriptor. Kept in one place so the
// flag word and the descriptor layout are written once.
.p2align 2
_capy_init_block:
    mov     x9, x1
    adrp    x10, __NSConcreteGlobalBlock@GOTPAGE
    ldr     x10, [x10, __NSConcreteGlobalBlock@GOTPAGEOFF]

    str     x10, [x0, #BLK_ISA]
    mov     w11, #BLOCK_IS_GLOBAL
    str     w11, [x0, #BLK_FLAGS]
    str     wzr, [x0, #BLK_RESERVED]
    str     x9, [x0, #BLK_INVOKE]
    str     x2, [x0, #BLK_DESC]

    str     xzr, [x2, #DSC_RESERVED]
    mov     x11, #BLOCK_SIZE
    str     x11, [x2, #DSC_SIZE]
    str     xzr, [x2, #DSC_COPY]
    str     xzr, [x2, #DSC_DISPOSE]
    ret

// void capy_on_start_vm(void *block /x0/)
// Runs on the VM queue and makes the call VZ insists happens there.
.globl  _capy_on_start_vm
.p2align 2
_capy_on_start_vm:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    adrp    x9, _capy_vm@PAGE
    add     x9, x9, _capy_vm@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, 9f
    adrp    x1, L_sel_vmstart@PAGE
    add     x1, x1, L_sel_vmstart@PAGEOFF
    adrp    x2, _capy_block_vmstart@PAGE
    add     x2, x2, _capy_block_vmstart@PAGEOFF
    bl      _capy_call1

9:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// void capy_on_stop_vm(void *block /x0/)
.globl  _capy_on_stop_vm
.p2align 2
_capy_on_stop_vm:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    adrp    x9, _capy_vm@PAGE
    add     x9, x9, _capy_vm@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, 9f
    adrp    x1, L_sel_vmstop@PAGE
    add     x1, x1, L_sel_vmstop@PAGEOFF
    adrp    x2, _capy_block_vmstart@PAGE
    add     x2, x2, _capy_block_vmstart@PAGEOFF
    bl      _capy_call1

9:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// void capy_on_connect_start(void *block /x0/)
// The slot is recovered from the starter block's address, same trick as the
// completion handler it then arms.
.globl  _capy_on_connect_start
.p2align 2
_capy_on_connect_start:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    adrp    x9, _capy_connect_blocks@PAGE
    add     x9, x9, _capy_connect_blocks@PAGEOFF
    sub     x10, x0, x9
    lsr     x19, x10, #5                // slot index

    // A scheduled retry outlives the connection that asked for it, so act only
    // on a slot that is still waiting for a guest channel, and never start a
    // second dial while one is in flight.
    mov     w0, w19
    bl      _capy_conn_at
    mov     x20, x0
    ldr     w9, [x20, #C_STATE]
    cmp     w9, #CS_CONNECTING
    b.ne    .Lcs_out
    ldr     w9, [x20, #C_FLAGS]
    mov     w10, #F_CONN_PEND
    tst     w9, w10
    b.ne    .Lcs_out

    // No guest, or a guest that refused to boot: nothing will ever answer, and
    // holding the client would just turn a clear failure into a hang.
    adrp    x9, _capy_vsock_dev@PAGE
    add     x9, x9, _capy_vsock_dev@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, .Lcs_refuse
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w9, [x9]
    cmp     w9, #VM_STATE_FAILED
    b.eq    .Lcs_refuse

    // Dial only once the guest says the engine answers. The relay starts
    // listening on 2375 in the first second of the boot, long before dockerd
    // exists, and a connect there succeeds and is hung up at once -- which the
    // docker client reports as EOF. engine-ready is touched only after
    // `docker version` has answered, so waiting for it keeps the client queued
    // instead of failing it.
    bl      _capy_engine_ready
    cbnz    w0, .Lcs_connect
    mov     w0, w19
    bl      _capy_retry_later
    b       .Lcs_out

.Lcs_connect:
    ldr     w9, [x20, #C_FLAGS]
    mov     w10, #F_CONN_PEND
    orr     w9, w9, w10
    str     w9, [x20, #C_FLAGS]

    adrp    x9, _capy_vsock_dev@PAGE
    add     x9, x9, _capy_vsock_dev@PAGEOFF
    ldr     x0, [x9]
    cbz     x0, .Lcs_refuse
    adrp    x1, L_sel_connect@PAGE
    add     x1, x1, L_sel_connect@PAGEOFF
    mov     w2, #CAPY_VSOCK_PORT
    rev     w2, w2                      // network order: VZ puts the port on the
                                        // wire little-endian and the Linux guest
                                        // compares bytes big-endian. Native
                                        // 2375 lands on port 0x47090000 and is
                                        // refused with ECONNRESET.
    lsl     x9, x19, #5
    adrp    x3, _capy_blocks@PAGE
    add     x3, x3, _capy_blocks@PAGEOFF
    add     x3, x3, x9
    bl      _capy_call2
    b       .Lcs_out

.Lcs_refuse:
    mov     x0, x20
    bl      _capy_proxy_close

.Lcs_out:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// int capy_engine_ready(void)
// 1 when <dir>/engine-ready exists. The guest touches that file itself, and
// only once `docker version` has come back from dockerd.
.p2align 2
_capy_engine_ready:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp

    adrp    x0, _capy_marker_path@PAGE
    add     x0, x0, _capy_marker_path@PAGEOFF
    adrp    x1, _capy_dir@PAGE
    add     x1, x1, _capy_dir@PAGEOFF
    mov     x2, #CAPY_HOME_MAX
    bl      _cb_strlcpy
    adrp    x0, _capy_marker_path@PAGE
    add     x0, x0, _capy_marker_path@PAGEOFF
    adrp    x1, L_marker_suffix@PAGE
    add     x1, x1, L_marker_suffix@PAGEOFF
    mov     x2, #CAPY_HOME_MAX
    bl      _capy_append

    adrp    x0, _capy_marker_path@PAGE
    add     x0, x0, _capy_marker_path@PAGEOFF
    mov     w1, #0
    bl      _access
    cmp     w0, #0
    cset    w0, eq

    ldp     x29, x30, [sp], #48
    ret

// void capy_retry_later(int slot /w0/)
// Queues this slot's connect block again in 300 ms, so the client keeps
// waiting while the guest boots. After 300 tries (90 s) the client is closed:
// a guest that never reaches the engine should fail like a broken backend
// rather than hold a socket open forever.
.p2align 2
_capy_retry_later:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w19, w0
    bl      _capy_conn_at
    mov     x20, x0

    ldr     w9, [x20, #C_RETRIES]
    add     w9, w9, #1
    str     w9, [x20, #C_RETRIES]
    cmp     w9, #300
    b.hi    .Lrl_close

    adrp    x0, L_dbg_retry@PAGE
    add     x0, x0, L_dbg_retry@PAGEOFF
    bl      _cb_debug
    mov     w0, #0
    movz    w1, #0xa300
    movk    w1, #0x11e1, lsl #16        // 300 ms in nanoseconds
    bl      _dispatch_time
    adrp    x9, _capy_vm_queue@PAGE
    add     x9, x9, _capy_vm_queue@PAGEOFF
    ldr     x1, [x9]
    lsl     x9, x19, #5
    adrp    x2, _capy_connect_blocks@PAGE
    add     x2, x2, _capy_connect_blocks@PAGEOFF
    add     x2, x2, x9
    bl      _dispatch_after
    b       9f

.Lrl_close:
    mov     x0, x20
    bl      _capy_proxy_close

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void capy_on_vm_start(void *block /x0/, id err /x1/)
// Runs on the VM queue. Only publishes state and pokes the loop.
.globl  _capy_on_vm_start
.p2align 2
_capy_on_vm_start:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x1
    cbz     x19, .Lstart_ok

    adrp    x0, L_err_boot@PAGE
    add     x0, x0, L_err_boot@PAGEOFF
    bl      _cb_fatal
    mov     x0, x19
    bl      _capy_nserr_desc
    cbz     x0, 1f
    bl      _cb_line
1:  adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    mov     w10, #VM_STATE_FAILED
    str     w10, [x9]
    b       .Lstart_wake

.Lstart_ok:
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w10, [x9]
    cmp     w10, #VM_STATE_STOPPING
    b.eq    .Lstart_stopped
    mov     w10, #VM_STATE_RUNNING
    str     w10, [x9]
    adrp    x0, L_vm_running@PAGE
    add     x0, x0, L_vm_running@PAGEOFF
    bl      _cb_note
    b       .Lstart_wake

.Lstart_stopped:
    mov     w10, #VM_STATE_STOPPED
    str     w10, [x9]

.Lstart_wake:
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    cbz     w0, 1f
    bl      _capy_kq_wake
1:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// void capy_on_vsock_connect(void *block /x0/, id conn /x1/, id err /x2/)
// The slot is derived from the block address: the pool is a fixed-stride array
// so (block - base) / 32 is the index that started this connection.
.globl  _capy_on_vsock_connect
.p2align 2
_capy_on_vsock_connect:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x20, x1                     // connection
    mov     x21, x2                     // error

    adrp    x9, _capy_blocks@PAGE
    add     x9, x9, _capy_blocks@PAGEOFF
    sub     x10, x0, x9
    lsr     x19, x10, #5                // slot index

    // This attempt has landed, whatever the answer was, so the slot may arm
    // another one.
    mov     w0, w19
    bl      _capy_conn_at
    ldr     w9, [x0, #C_FLAGS]
    mov     w10, #F_CONN_PEND
    bic     w9, w9, w10
    str     w9, [x0, #C_FLAGS]

    cbz     x21, .Lvsc_ok

    // The guest refused or the device went away. If the engine has not said it
    // is up yet, keep the client queued and try again; a docker command issued
    // right after `capybara start` then waits for the engine instead of
    // failing with EOF. A ready engine means the failure is real.
    adrp    x9, _capy_vm_state@PAGE
    add     x9, x9, _capy_vm_state@PAGEOFF
    ldr     w9, [x9]
    cmp     w9, #VM_STATE_FAILED
    b.eq    .Lvsc_refuse

    bl      _capy_engine_ready
    cbnz    w0, .Lvsc_refuse

    mov     w0, w19
    bl      _capy_retry_later
    b       .Lvsc_wake

.Lvsc_refuse:
    adrp    x0, L_err_connect@PAGE
    add     x0, x0, L_err_connect@PAGEOFF
    bl      _cb_debug
    mov     x0, x21
    bl      _capy_nserr_desc
    cbz     x0, 1f
    bl      _cb_line
1:  mov     w0, w19
    bl      _capy_conn_at
    bl      _capy_proxy_close
    b       .Lvsc_wake

.Lvsc_ok:
    cbz     x20, .Lvsc_wake

    mov     x0, x20
    adrp    x1, L_sel_filefd@PAGE
    add     x1, x1, L_sel_filefd@PAGEOFF
    bl      _capy_call0
    mov     w22, w0                     // raw file descriptor

    // non-blocking: the kqueue loop must never sit in a read on this fd
    mov     w0, w22
    mov     w1, #F_SETFL
    mov     w2, #O_NONBLOCK
    bl      _cb_fcntl

    // Retain the connection object. The descriptor belongs to it, so letting
    // the object go would pull the fd out from under the proxy.
    lsl     x9, x19, #3
    adrp    x10, _capy_vsock_conns@PAGE
    add     x10, x10, _capy_vsock_conns@PAGEOFF
    add     x10, x10, x9
    str     x20, [x10]
    mov     x0, x20
    bl      _capy_retain

    mov     w0, w19
    bl      _capy_conn_at
    str     w22, [x0, #C_VSOCK]
    ldr     w9, [x0, #C_STATE]
    cmp     w9, #CS_DEAD
    b.ne    .Lvsc_wake

    // the client gave up while we were connecting; do not resurrect the slot
    mov     w0, w22
    bl      _close

.Lvsc_wake:
    adrp    x9, _capy_kq@PAGE
    add     x9, x9, _capy_kq@PAGEOFF
    ldr     w0, [x9]
    cbz     w0, 1f
    bl      _capy_kq_wake
1:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #80
    ret

.section __TEXT,__const
.p2align 3
L_cls_vm:         .asciz "VZVirtualMachine"
L_cls_cfg:        .asciz "VZVirtualMachineConfiguration"
L_cls_boot:       .asciz "VZLinuxBootLoader"
L_cls_entropy:    .asciz "VZVirtioEntropyDeviceConfiguration"
L_cls_serial:     .asciz "VZVirtioConsoleDeviceSerialPortConfiguration"
L_cls_attach:     .asciz "VZFileHandleSerialPortAttachment"
L_cls_fh:         .asciz "NSFileHandle"
L_cls_shared:     .asciz "VZSharedDirectory"
L_cls_single:     .asciz "VZSingleDirectoryShare"
L_cls_fs:         .asciz "VZVirtioFileSystemDeviceConfiguration"
L_cls_sockcfg:    .asciz "VZVirtioSocketDeviceConfiguration"
L_cls_netcfg:     .asciz "VZVirtioNetworkDeviceConfiguration"
L_cls_nat:        .asciz "VZNATNetworkDeviceAttachment"

L_sel_supported:  .asciz "isSupported"
L_sel_cpus:       .asciz "setCPUCount:"
L_sel_mem:        .asciz "setMemorySize:"
L_sel_boot_init:  .asciz "initWithKernelURL:"
L_sel_cmdline:    .asciz "setCommandLine:"
L_sel_ramdisk:    .asciz "setInitialRamdiskURL:"
L_sel_setboot:    .asciz "setBootLoader:"
L_sel_setentropy: .asciz "setEntropyDevices:"
L_sel_setserial:  .asciz "setSerialPorts:"
L_sel_setattach:  .asciz "setAttachment:"
L_sel_serialinit: .asciz "initWithFileHandleForReading:fileHandleForWriting:"
L_sel_shared_init: .asciz "initWithURL:readOnly:"
L_sel_single_init: .asciz "initWithDirectory:"
L_sel_fs_init:    .asciz "initWithTag:"
L_sel_setshare:   .asciz "setShare:"
L_sel_setdirs:    .asciz "setDirectorySharingDevices:"
L_sel_setsockets: .asciz "setSocketDevices:"
L_sel_setnet:     .asciz "setNetworkDevices:"
L_sel_validate:   .asciz "validateWithError:"
L_sel_alloc:      .asciz "alloc"
L_sel_out:        .asciz "fileHandleWithStandardOutput"
L_sel_vminit:     .asciz "initWithConfiguration:queue:"
L_sel_sockdevs:   .asciz "socketDevices"
L_sel_objat:      .asciz "objectAtIndex:"
L_sel_vmstart:    .asciz "startWithCompletionHandler:"
L_sel_vmstop:     .asciz "stopWithCompletionHandler:"
L_sel_connect:    .asciz "connectToPort:completionHandler:"
L_cls_diskatt:    .asciz "VZDiskImageStorageDeviceAttachment"
L_cls_block:      .asciz "VZVirtioBlockDeviceConfiguration"
L_sel_diskinit:   .asciz "initWithURL:readOnly:error:"
L_sel_blockinit:  .asciz "initWithAttachment:"
L_sel_setstorage: .asciz "setStorageDevices:"
L_disk_setup:     .asciz "test -f \"$HOME/.capybara/disk.img\" || dd if=/dev/zero of=\"$HOME/.capybara/disk.img\" bs=1 count=0 seek=32g >/dev/null 2>&1"
L_sel_filefd:     .asciz "fileDescriptor"

L_queue_label:    .asciz "dev.capybara.vm"
L_cmdline:        .asciz "console=hvc0 rootfstype=virtiofs root=capyfs rw init=/init quiet"
L_tag_str:        .asciz "capyfs"
L_tag_home:       .asciz "home"
L_capyhome_prefix: .asciz " capyhome="
L_sel_addobj:     .asciz "arrayByAddingObject:"

L_uncaught:        .asciz "uncaught Objective-C exception"
L_sel_reason:      .asciz "reason"
L_sel_utf8out:     .asciz "UTF8String"
L_err_unsupported: .asciz "virtualization is not available on this system"
L_err_alloc:       .asciz "could not build the VM configuration"
L_err_invalid:     .asciz "VM configuration rejected"
L_err_boot:        .asciz "guest failed to boot"
L_err_connect:     .asciz "vsock connection to the guest failed"
L_marker_suffix:  .asciz "/engine-ready"
L_dbg_retry:      .asciz "guest still booting, retrying the vsock connect"
L_vm_running:      .asciz "guest running"

.bss
.p2align 4
.globl  _capy_cmdline_buf
_capy_cmdline_buf: .space CAPY_CMDLINE_MAX
.p2align 4
.globl  _capy_marker_path
_capy_marker_path: .space CAPY_HOME_MAX
.p2align 4
.globl  _capy_vm
_capy_vm:           .space 8
.globl  _capy_vsock_dev
_capy_vsock_dev:    .space 8
.globl  _capy_vsock_conns
_capy_vsock_conns:  .space (CAPY_POOL_CONNS * 8)

.p2align 4
.globl  _capy_blocks
_capy_blocks:       .space (CAPY_POOL_CONNS * BLOCK_SIZE)
.globl  _capy_block_desc
_capy_block_desc:   .space (CAPY_POOL_CONNS * BLOCK_SIZE)
.globl  _capy_block_vmstart
_capy_block_vmstart: .space BLOCK_SIZE
.globl  _capy_block_desc_vm
_capy_block_desc_vm: .space BLOCK_SIZE

.globl  _capy_block_starter
_capy_block_starter: .space BLOCK_SIZE
.globl  _capy_block_starter_desc
_capy_block_starter_desc: .space BLOCK_SIZE
.globl  _capy_block_stopper
_capy_block_stopper: .space BLOCK_SIZE
.globl  _capy_block_stopper_desc
_capy_block_stopper_desc: .space BLOCK_SIZE

.globl  _capy_connect_blocks
_capy_connect_blocks: .space (CAPY_POOL_CONNS * BLOCK_SIZE)
.globl  _capy_connect_desc
_capy_connect_desc: .space (CAPY_POOL_CONNS * BLOCK_SIZE)

.globl  _capy_vm_queue
_capy_vm_queue: .space 8
