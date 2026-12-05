// guest/init.s -- PID 1 inside the VM.
//
// Targets Linux arm64 and builds with clang -target aarch64-unknown-linux-gnu.
// There is no libc: every call is `mov x8, <nr>; svc #0` and the return value is
// a negative errno on failure.
//
// What it does, in order:
//   1. mounts /proc, /sys, /dev and the virtiofs share the host exports
//   2. listens on AF_VSOCK port 2375
//   3. for each connection, connects to the container engine's unix socket and
//      copies bytes in both directions
//
// The relay is two processes per connection, not a poll loop. Each direction is
// a blocking read followed by a blocking write; that is the fewest instructions
// that can carry a byte stream and it means a half-closed peer cannot wedge the
// other direction.
//
// Networking is split on purpose. This init only loads the kernel modules:
// vsock for the relay, and virtio-net with its failover dependencies so the
// host's VZNATNetworkDeviceAttachment has a driver to bind to. Bringing eth0 up
// is left to the distro userspace, which has a DHCP client; there is no netlink
// code here.
//
// arm64 Linux syscall numbers used below, from asm-generic/unistd.h:
//   mkdirat 34  mount 40  umount2 39  openat 56  close 57  read 63
//   write 64   exit 93   exit_group 94  socket 198  bind 200  listen 201
//   accept 202  connect 203  clone 220  sched_yield 124  nanosleep 101
//
// struct sockaddr_vm on Linux:
//   sa_family u16 @0, reserved1 u16 @2, port u32 @4, cid u32 @8, flags u8 @12
//   port and cid are network byte order
//
// struct sockaddr_un on Linux (no sun_len, unlike Darwin):
//   sa_family u16 @0, sun_path @2

.equ NR_MKDIRAT,    34
.equ NR_MOUNT,      40
.equ NR_UMOUNT2,    39
.equ NR_OPENAT,     56
.equ NR_FCHDIR,     50
.equ NR_CHROOT,     51
.equ NR_EXECVE,     221
.equ NR_CLOSE,      57
.equ NR_READ,       63
.equ NR_WRITE,      64
.equ NR_EXIT,       93
.equ NR_EXIT_GROUP, 94
.equ NR_SOCKET,     198
.equ NR_BIND,       200
.equ NR_LISTEN,     201
.equ NR_ACCEPT,     202
.equ NR_CONNECT,    203
.equ NR_CLONE,      220
.equ NR_NANOSLEEP,  101
.equ NR_GETPID,     172
.equ NR_SHUTDOWN,   210
.equ SHUT_WR,       1
.equ NR_FINIT_MODULE, 273
.equ NR_OPENAT,     56
.equ NR_FCHDIR,     50
.equ NR_CHROOT,     51
.equ NR_EXECVE,     221
.equ AT_FDCWD,      -100
.equ O_RDONLY,      0

.equ AF_UNIX,       1
.equ AF_VSOCK,      40
.equ SOCK_STREAM,   1

.equ AT_FDCWD,      -100
.equ CLONE_SIGCHLD, 17              // SIGCHLD, no CLONE_VM: a real process

.equ VSOCK_PORT,    2375
.equ VMADDR_CID_ANY,     0xffffffff
.equ VSOCK_BACKLOG, 16

.equ MS_NOSUID,     2
.equ MS_NODEV,      4
.equ MS_NOEXEC,     8

.equ COPY_CHUNK,    4096

// syscall trampoline. x8 carries the number, x0..x5 the arguments.
.macro SYSCALL n
    mov     x8, #\n
    svc     #0
.endm

// ELF position-independent address load. The Mach-O side spells this
// adrp/add with @PAGE; Linux code uses :lo12: on the low half.
.macro LOADR reg, sym
    adrp    \reg, \sym
    add     \reg, \reg, :lo12:\sym
.endm

.section .text
.globl _start
.p2align 4
_start:
    // a process that is not PID 1 is useless here
    SYSCALL NR_GETPID
    cmp     x0, #1
    b.eq    1f
    mov     x0, #0
    b       .Lsleep_forever
1:
    // The serial console is fd 1 once the kernel execs this as init. Printing
    // where we are is the difference between a working boot and a silent one.
    LOADR   x1, s_banner
    mov     x0, #1
    mov     x2, #banner_len
    SYSCALL NR_WRITE

    bl      mounts_init

    // The test kernel carries vsock and virtio-net as modules. Without vsock
    // the relay never listens; without virtio-net the guest sees only lo, no
    // matter what the host attaches. Load them before trying either.
    LOADR   x0, s_mod_vsock
    bl      load_one
    mov     x19, x0
    cbnz    x0, 1f
    LOADR   x0, s_mod_common
    bl      load_one
    mov     x19, x0
    cbnz    x0, 2f
    LOADR   x0, s_mod_virtio
    bl      load_one
    mov     x19, x0
    cbnz    x0, 3f
    // net_failover pulls in failover, so that one has to be resident first or
    // virtio_net loads with unresolved symbols and never probes.
    LOADR   x0, s_mod_failover
    bl      load_one
    LOADR   x0, s_mod_netfail
    bl      load_one
    LOADR   x0, s_mod_net
    bl      load_one
    mov     x19, x0
    cbnz    x0, 3f
    LOADR   x1, s_mod_ok
    mov     x0, #1
    mov     x2, #mod_ok_len
    SYSCALL NR_WRITE
    b       4f
1:  mov     x0, x19
    bl      print_errno
    b       4f
2:  mov     x0, x19
    bl      print_errno
    b       4f
3:  mov     x0, x19
    bl      print_errno


4:
    // Storage and network modules the userspace needs. Loading them here, in
    // process, avoids one fork/exec per module: 700 insmod runs cost 12 s.
    LOADR   x0, s_mod_virtblk
    bl      load_one
    LOADR   x0, s_mod_overlay
    bl      load_one
    LOADR   x0, s_mod_jbd2
    bl      load_one
    LOADR   x0, s_mod_mbcache
    bl      load_one
    LOADR   x0, s_mod_crc16
    bl      load_one
    LOADR   x0, s_mod_ext4
    bl      load_one
    LOADR   x0, s_mod_llc
    bl      load_one
    LOADR   x0, s_mod_stp
    bl      load_one
    LOADR   x0, s_mod_bridge
    bl      load_one
    LOADR   x0, s_mod_brnet
    bl      load_one
    LOADR   x0, s_mod_veth
    bl      load_one

    // netfilter set, listed one path per line; three passes resolve the
    // dependency order without needing a topological sort at build time.
    bl      load_manifest
    bl      load_manifest
    bl      load_manifest

    LOADR   x1, s_mounted
    mov     x0, #1
    mov     x2, #mounted_len
    SYSCALL NR_WRITE

    // Hand the machine over to a real userspace: chroot into the distro root
    // packed at /rootfs, mount the pseudo filesystems inside it, start the
    // first-boot script in a child, and keep PID 1 free for the relay.
    LOADR   x0, s_rootfs
    mov     x1, #AT_FDCWD
    mov     x2, #O_RDONLY
    mov     x3, #0
    mov     x9, x0
    mov     x0, x1
    mov     x1, x9
    mov     x2, #O_RDONLY
    mov     x3, #0
    SYSCALL NR_OPENAT
    cmp     x0, #0
    b.lt    7f
    SYSCALL NR_FCHDIR
    LOADR   x0, s_dot
    SYSCALL NR_CHROOT
    cmp     x0, #0
    b.lt    7f

    bl      mounts_init

    mov     x0, #CLONE_SIGCHLD
    mov     x1, xzr
    mov     x2, xzr
    mov     x3, xzr
    mov     x4, xzr
    SYSCALL NR_CLONE
    cmp     x0, #0
    b.gt    8f
    cmp     x0, #0
    b.lt    7f

    LOADR   x0, s_sh
    LOADR   x1, argv_boot
    mov     x2, xzr
    SYSCALL NR_EXECVE
    mov     x0, #0
    SYSCALL NR_EXIT

8:  bl      relay_loop

7:  // no rootfs: still serve the relay rather than spin
    bl      relay_loop

// mounts_init -- /proc, /sys, /dev and the host share.
mounts_init:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp

    LOADR   x0, s_proc
    LOADR   x1, s_proc_dir
    LOADR   x2, s_proc_fs
    mov     x3, xzr
    mov     x4, xzr
    bl      do_mount

    LOADR   x0, s_sysfs
    LOADR   x1, s_sys_dir
    LOADR   x2, s_sysfs_fs
    mov     x3, xzr
    mov     x4, xzr
    bl      do_mount

    LOADR   x0, s_devtmpfs
    LOADR   x1, s_dev_dir
    LOADR   x2, s_devtmpfs_fs
    mov     x3, xzr
    mov     x4, xzr
    bl      do_mount

    // host share. The tag has to match VZVirtioFileSystemDeviceConfiguration
    // in src/vmm/vz_vm.s and the mountpoint has to exist in the initramfs.
    LOADR   x0, s_host_tag
    LOADR   x1, s_host_dir
    LOADR   x2, s_virtiofs
    mov     x3, #(MS_NOSUID | MS_NOEXEC)
    mov     x4, xzr
    bl      do_mount

    ldp     x29, x30, [sp], #16
    ret

// do_mount(source x0, target x1, fstype x2, flags x3, data x4)
// A failure here is not fatal: a guest without /proc still runs the relay, and
// failing the mount should not turn into a kernel panic by exiting as PID 1.
do_mount:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    SYSCALL NR_MOUNT
    ldp     x29, x30, [sp], #16
    ret

// relay_loop -- one listening vsock socket, one child per connection.
// print_errno(x0) -- one line, "E" plus the low byte in hex, so a failing
// module load reports the kernel's answer instead of our guess.
print_errno:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    cmp     x0, #0
    b.ge    1f
    neg     x0, x0
1:  and     w0, w0, #0xff
    LOADR   x19, hexbuf
    mov     w9, #69
    strb    w9, [x19]
    lsr     w10, w0, #4
    bl      nibble
    strb    w11, [x19, #1]
    and     w10, w0, #0xf
    bl      nibble
    strb    w11, [x19, #2]
    mov     w9, #10
    strb    w9, [x19, #3]
    mov     x0, #1
    mov     x1, x19
    mov     x2, #4
    SYSCALL NR_WRITE

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

nibble:
    add     w11, w10, #48
    cmp     w11, #57
    b.le    1f
    add     w11, w11, #7
1:  ret


// load_manifest -- load every module path listed in /mods/load.list,
// one path per line. Errors are ignored, as with load_one: a module that is
// already there or whose symbols are not ready yet is retried on the next pass.
load_manifest:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x0, #AT_FDCWD
    LOADR   x1, s_mod_manifest
    mov     x2, #O_RDONLY
    mov     x3, #0
    SYSCALL NR_OPENAT
    cmp     x0, #0
    b.lt    9f
    mov     x19, x0

    mov     x0, x19
    LOADR   x1, manifest_buf
    mov     x2, #16384
    SYSCALL NR_READ
    mov     x21, x0
    mov     x0, x19
    SYSCALL NR_CLOSE
    cmp     x21, #0
    b.le    9f

    LOADR   x20, manifest_buf
    add     x21, x20, x21

1:  cmp     x20, x21
    b.hs    9f
    ldrb    w9, [x20]
    cmp     w9, #47                      // '/'
    b.eq    2f
    add     x20, x20, #1
    b       1b

2:  mov     x22, x20
3:  cmp     x22, x21
    b.hs    4f
    ldrb    w9, [x22]
    cmp     w9, #10
    b.eq    4f
    cmp     w9, #13
    b.eq    4f
    add     x22, x22, #1
    b       3b

4:  strb    wzr, [x22]
    mov     x0, x20
    bl      load_one
    add     x20, x22, #1
    b       1b

9:  ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// load_one(path /x0/) -- openat + finit_module, errors ignored. A module that
// is already loaded, or missing, is not a reason to stop the boot.
load_one:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    mov     x0, #AT_FDCWD
    mov     x1, x19
    mov     x2, #O_RDONLY
    mov     x3, #0
    SYSCALL NR_OPENAT
    cmp     x0, #0
    b.lt    9f

    LOADR   x1, s_noargs                // empty string, not NULL
    mov     x2, #0                      // flags
    SYSCALL NR_FINIT_MODULE
    b       8f

9:  mov     x0, #-999
8:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

relay_loop:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp

    // listen_fd = socket(AF_VSOCK, SOCK_STREAM, 0)
1:  mov     x0, #AF_VSOCK
    mov     x1, #SOCK_STREAM
    mov     x2, #0
    SYSCALL NR_SOCKET
    cmp     x0, #0
    b.ge    2f
    LOADR   x1, s_err_socket
    mov     x0, #1
    mov     x2, #err_socket_len
    SYSCALL NR_WRITE
    mov     x0, #1
    b       .Lsleep_forever

2:  mov     x19, x0                  // listen_fd

    // bind to VMADDR_CID_ANY:VSOCK_PORT
    LOADR   x9, vm_addr
    mov     w10, #AF_VSOCK
    strh    w10, [x9]
    mov     w10, #VMADDR_CID_ANY
    str     w10, [x9, #8]
    mov     w10, #VSOCK_PORT
    rev     w10, w10                    // svm_port is network byte order
    str     w10, [x9, #4]

    mov     x0, x19
    mov     x1, x9
    mov     x2, #16
    SYSCALL NR_BIND
    cmp     x0, #0
    b.ge    3f
    LOADR   x1, s_err_bind
    mov     x0, #1
    mov     x2, #err_bind_len
    SYSCALL NR_WRITE
    mov     x0, x19
    SYSCALL NR_CLOSE
    mov     x0, #2
    b       .Lsleep_forever

3:  LOADR   x1, s_listening
    mov     x0, #1
    mov     x2, #listening_len
    SYSCALL NR_WRITE

    mov     x0, x19
    mov     x1, #VSOCK_BACKLOG
    SYSCALL NR_LISTEN

.accept_loop:
    mov     x0, x19
    mov     x1, xzr
    mov     x2, xzr
    SYSCALL NR_ACCEPT
    cmp     x0, #0
    b.lt    .accept_retry
    mov     x20, x0

    // child inherits both fds; the parent drops its copy and keeps accepting
    mov     x0, #CLONE_SIGCHLD
    mov     x1, xzr
    mov     x2, xzr
    mov     x3, xzr
    mov     x4, xzr
    SYSCALL NR_CLONE
    cmp     x0, #0
    b.lt    .accept_retry
    b.gt    .parent_side

    // child: serve the connection, then exit this process only
    mov     x0, x20
    bl      serve
    mov     x0, #0
    SYSCALL NR_EXIT

.parent_side:
    mov     x0, x20
    SYSCALL NR_CLOSE
    b       .accept_loop

.accept_retry:
    // EMFILE and friends: back off briefly instead of spinning as PID 1
    sub     sp, sp, #32
    mov     x0, sp
    mov     x1, #0
    str     xzr, [x0]
    mov     x2, #15625               // 15625 << 6 == 1e6 ns == 200ms
    lsl     x2, x2, #6
    str     x2, [x0, #8]
    SYSCALL NR_NANOSLEEP
    add     sp, sp, #32
    b       .accept_loop

// serve(conn_fd x0) -- connect to the container engine and copy both ways.
// The two directions run as separate processes so neither read can block the
// other.
serve:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0                  // vsock side

    // unix socket to the engine
    mov     x0, #AF_UNIX
    mov     x1, #SOCK_STREAM
    mov     x2, #0
    SYSCALL NR_SOCKET
    cmp     x0, #0
    b.lt    .serve_out
    mov     x20, x0

    LOADR   x9, un_addr
    mov     w10, #AF_UNIX
    strh    w10, [x9]
    add     x10, x9, #2
    LOADR   x11, s_docker_sock
    mov     x12, #0
4:  ldrb    w13, [x11, x12]
    strb    w13, [x10, x12]
    cbz     w13, 5f
    add     x12, x12, #1
    b       4b
5:
    mov     x0, x20
    add     x1, x9, #0
    mov     x2, x12
    add     x2, x2, #3               // family (2) + path + NUL
    SYSCALL NR_CONNECT
    cmp     x0, #0
    b.lt    .serve_close_conn

    // child A: engine -> guest
    mov     x0, #CLONE_SIGCHLD
    mov     x1, xzr
    mov     x2, xzr
    mov     x3, xzr
    mov     x4, xzr
    SYSCALL NR_CLONE
    cmp     x0, #0
    b.lt    .serve_close_both
    b.gt    6f

    mov     x0, x20
    mov     x1, x19
    bl      copy

    // The engine closed its side. Shut down just the write half of the vsock:
    // the host then sees end-of-stream (docker attach, docker compose up) while
    // the parent can still drain anything the client sends. Closing the whole
    // connection here instead loses the tail and shows up as "unexpected EOF".
    mov     x0, x19
    mov     x1, #SHUT_WR
    mov     x8, #NR_SHUTDOWN
    svc     #0
    mov     x0, #0
    SYSCALL NR_EXIT

6:  // parent of A: guest -> engine, then close
    mov     x0, x19
    mov     x1, x20
    bl      copy
    mov     x0, x20
    SYSCALL NR_CLOSE
    mov     x0, x19
    SYSCALL NR_CLOSE

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

.serve_close_both:
    mov     x0, x20
    SYSCALL NR_CLOSE
.serve_close_conn:
    mov     x0, x19
    SYSCALL NR_CLOSE
.serve_out:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// copy(src x0, dst x1) -- blocking read/write until EOF or error.
copy:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0
    mov     x20, x1
    LOADR   x22, copy_buf

.copy_loop:
    mov     x1, x22
    mov     x0, x19
    mov     x2, #COPY_CHUNK
    SYSCALL NR_READ
    cmp     x0, #0
    b.le    .copy_done              // 0 is EOF, negative is an error

    mov     x21, x0
    mov     x9, x22                 // cursor
    mov     x10, x21                // remaining
.copy_write:
    mov     x0, x20
    mov     x1, x9
    mov     x2, x10
    SYSCALL NR_WRITE
    cmp     x0, #0
    b.le    .copy_done
    add     x9, x9, x0
    sub     x10, x10, x0
    cbnz    x10, .copy_write
    b       .copy_loop

.copy_done:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// A PID 1 that returns is a kernel panic. Park here instead of exiting.
.Lsleep_forever:
    sub     sp, sp, #32
    mov     x9, #5                   // tv_sec
    str     x9, [sp]
    str     xzr, [sp, #8]            // tv_nsec
    mov     x0, sp
    mov     x1, #0                   // no remaining-time out pointer
    SYSCALL NR_NANOSLEEP
    add     sp, sp, #32
    b       .Lsleep_forever

.section .rodata
s_proc:         .asciz "proc"
s_proc_dir:     .asciz "/proc"
s_proc_fs:      .asciz "proc"
s_sysfs:        .asciz "sysfs"
s_sys_dir:      .asciz "/sys"
s_sysfs_fs:     .asciz "sysfs"
s_devtmpfs:     .asciz "devtmpfs"
s_dev_dir:      .asciz "/dev"
s_devtmpfs_fs:  .asciz "devtmpfs"
s_host_tag:     .asciz "capyfs"
s_host_dir:     .asciz "/mnt/host"
s_virtiofs:     .asciz "virtiofs"
s_docker_sock:  .asciz "/var/run/docker.sock"
s_noargs:       .asciz ""
s_rootfs:       .asciz "/rootfs"
s_dot:          .asciz "."
s_sh:           .asciz "/bin/sh"
s_boot:         .asciz "/etc/capybara-boot.sh"
s_mod_vsock:    .asciz "/mods/vsock.ko"
s_mod_common:   .asciz "/mods/vmw_vsock_virtio_transport_common.ko"
s_mod_virtio:   .asciz "/mods/vmw_vsock_virtio_transport.ko"
s_mod_failover: .asciz "/mods/failover.ko"
s_mod_netfail:  .asciz "/mods/net_failover.ko"
s_mod_net:      .asciz "/mods/virtio_net.ko"
s_mod_overlay:  .asciz "/mods/overlay.ko"
s_mod_virtblk:  .asciz "/mods/virtio_blk.ko"
s_mod_jbd2:     .asciz "/mods/jbd2.ko"
s_mod_mbcache:  .asciz "/mods/mbcache.ko"
s_mod_crc16:    .asciz "/mods/crc16.ko"
s_mod_ext4:     .asciz "/mods/ext4.ko"
s_mod_llc:      .asciz "/mods/llc.ko"
s_mod_stp:      .asciz "/mods/stp.ko"
s_mod_bridge:   .asciz "/mods/bridge.ko"
s_mod_brnet:    .asciz "/mods/br_netfilter.ko"
s_mod_veth:     .asciz "/mods/veth.ko"
s_mod_manifest: .asciz "/mods/load.list"
s_mod_sleeper:  .asciz ""
s_mod_ok:       .ascii "capybara guest init: vsock and net modules loaded\n"
s_mod_ok_end:
s_mod_f1:       .ascii "1"
s_mod_f2:       .ascii "2"
s_mod_f3:       .ascii "3"
.equ mod_ok_len,   (s_mod_ok_end - s_mod_ok)

s_err_socket:   .ascii "capybara guest init: AF_VSOCK socket failed (kernel has no vsock?)\n"
s_err_socket_end:
s_err_bind:     .ascii "capybara guest init: vsock bind failed (no virtio-vsock device?)\n"
s_err_bind_end:

s_banner:       .ascii "capybara guest init: starting\n"
s_banner_end:
s_mounted:      .ascii "capybara guest init: mounts done\n"
s_mounted_end:
s_listening:    .ascii "capybara guest init: listening on vsock 2375\n"
s_listening_end:

.equ err_socket_len,  (s_err_socket_end - s_err_socket)
.equ err_bind_len,    (s_err_bind_end - s_err_bind)
.equ banner_len,     (s_banner_end - s_banner)
.equ mounted_len,    (s_mounted_end - s_mounted)
.equ listening_len,  (s_listening_end - s_listening)

.section .bss
.p2align 4
manifest_buf:   .space 16384
vm_addr:        .space 16
hexbuf:         .space 8
un_addr:        .space 110
copy_buf:       .space COPY_CHUNK

.section .data
.p2align 3
argv_boot:      .quad s_sh, s_boot, 0
