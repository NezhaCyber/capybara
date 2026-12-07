// platform.inc -- the seam between the portable core and the OS backend.
//
// This file exists to make the boundary explicit rather than implied. Read it
// before moving anything between modules.
//
// Portable today, no OS assumptions beyond a POSIX-shaped libc:
//
//   src/sys/mem.s        memcpy, memset, strlen, strcmp, strlcpy, utoa, atou
//   src/sys/paths.s      $HOME expansion, mkdir
//   src/net/ringbuf.s    the ring itself, pure index arithmetic
//   src/cli/argv.s       argument scanning
//   src/daemon/ipc.s     the control protocol: parse a verb, write a reply
//
// Not portable, and each one is a backend job rather than a port:
//
//   src/net/kqueue_loop.s   kqueue -> epoll (Linux) / IOCP or select (Windows)
//   src/daemon/daemon.s     fork+setsid -> fork (Linux) / CreateProcess (Windows)
//                           unix listeners -> AF_UNIX on Linux, named pipes on
//                           Windows
//   src/vmm/objc.s          libobjc, which has no equivalent off macOS
//   src/vmm/vz_vm.s         Virtualization.framework
//
// A backend has to provide exactly these entry points. The macOS ones live in
// src/net/kqueue_loop.s, src/daemon/daemon.s and src/vmm/vz_vm.s:
//
//   int   plat_kq_create(void)
//   int   plat_kq_arm(int kq, int fd, int filter, uint32 flags, void *udata)
//   int   plat_kq_wait(int kq, struct kevent *evs, int max, int timeout_ms)
//   int   plat_kq_wake(int kq)
//   int   plat_listen_unix(const char *path)
//   int   plat_daemonize(void)
//   int   plat_vm_start(void)
//   void  plat_vm_stop(void)
//   void  plat_vm_connect_vsock(int slot)
//
// The sizes that differ between the platforms and are hardcoded in the macOS
// paths: kevent is 64 bytes and has no epoll counterpart; sockaddr_un carries a
// sun_len byte on Darwin and does not on Linux; binding a unix socket needs
// sun_path at offset 2 on both but for different reasons.
//
// Nothing here is compiled conditionally yet. When a second backend exists this
// file becomes the header that selects one, and the Makefile grows a PLAT
// variable that picks the directory. Until then `make` refuses to build on a
// host without the macOS pieces rather than producing something broken -- see
// the guard in the Makefile.

.equ PLAT_MACOS,    1
.equ PLAT_LINUX,    2
.equ PLAT_WINDOWS,  3
.equ PLAT_TERMUX,   4
