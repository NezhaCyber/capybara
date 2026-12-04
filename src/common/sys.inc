// sys.inc -- numeric constants pulled out of the Darwin headers.
//
// Layouts below are the ones the SDK headers actually produce for arm64, not
// the generic POSIX versions. sockaddr_un is the usual offender: Darwin puts
// sun_len in front of sun_family, so sun_path starts at byte 2, not byte 2 of a
// 2-byte family field like Linux.
//
//   struct kevent   ident 0, filter 8, flags 10, fflags 12, data 16,
//                   udata 24, ext[4] 32..64                     -> 64 bytes
//   struct sockaddr_un  sun_len 0, sun_family 1, sun_path 2     -> 106 bytes
//
// Every value here has been checked against the 26.0 SDK headers; if you bump
// the SDK and one of them drifts, structs.s is where the assert lives.

// ---------------------------------------------------------------------------
// kevent: filters
.equ EVFILT_READ,        -1
.equ EVFILT_WRITE,       -2
.equ EVFILT_USER,       -10

// kevent: flags
.equ EV_ADD,            0x0001
.equ EV_DELETE,         0x0002
.equ EV_ENABLE,         0x0004
.equ EV_DISABLE,        0x0008
.equ EV_ONESHOT,        0x0010
.equ EV_CLEAR,          0x0020
.equ EV_RECEIPT,        0x0040
.equ EV_EOF,            0x8000
.equ EV_ERROR,          0x4000
.equ NOTE_TRIGGER,      0x01000000

// kevent field offsets and total size (see header comment)
.equ KE_IDENT,          0
.equ KE_FILTER,         8
.equ KE_FLAGS,          10
.equ KE_FFLAGS,         12
.equ KE_DATA,           16
.equ KE_UDATA,          24
.equ KE_EXT,            32
.equ KE_SIZE,           64

// struct sockaddr_un
.equ SU_LEN,            0
.equ SU_FAMILY,         1
.equ SU_PATH,           2
.equ SU_PATH_MAX,       104
.equ SU_SIZE,           106

// struct timespec (arm64: 64-bit tv_sec, 64-bit tv_nsec)
.equ TS_SEC,            0
.equ TS_NSEC,           8
.equ TS_SIZE,           16

// ---------------------------------------------------------------------------
// socket
.equ AF_UNIX,           1
.equ SOCK_STREAM,       1
.equ SOL_SOCKET,        0xffff
.equ SO_REUSEADDR,      0x0004
.equ SO_LINGER,         0x0080
.equ SO_NOSIGPIPE,      0x1022

// fcntl
.equ F_GETFD,           1
.equ F_SETFD,           2
.equ F_GETFL,           3
.equ F_SETFL,           4
.equ FD_CLOEXEC,        1
.equ O_NONBLOCK,        0x0004

// open
.equ O_RDONLY,          0x0000
.equ O_WRONLY,          0x0001
.equ O_RDWR,            0x0002
.equ O_CREAT,           0x0200
.equ O_TRUNC,           0x0400
.equ O_APPEND,          0x0008

// access
.equ F_OK,              0
.equ R_OK,              4
.equ W_OK,              2

// signals
.equ SIGHUP,            1
.equ SIGKILL,           9
.equ SIGPIPE,           13
.equ SIGTERM,           15
.equ SIG_IGN,           1

// waitpid
.equ WNOHANG,           1

// ---------------------------------------------------------------------------
// errno values we branch on. Darwin numbering, not Linux.
.equ EPERM,             1
.equ ENOENT,            2
.equ EINTR,             4
.equ EIO,               5
.equ ENOMEM,            12
.equ EEXIST,            17
.equ EINVAL,            22
.equ ENOTDIR,           20
.equ EPIPE,             32
.equ EAGAIN,            35
.equ EWOULDBLOCK,       35
.equ EINPROGRESS,       36
.equ EALREADY,          37
.equ EADDRINUSE,        48
.equ ECONNRESET,        54
.equ ENOBUFS,           55
.equ EISCONN,           56
.equ ENOTCONN,          57
.equ ECONNREFUSED,      61
.equ ENAMETOOLONG,      63

// process
.equ EXIT_SUCCESS,      0
.equ EXIT_FAILURE,      1
.equ STDIN_FILENO,      0
.equ STDOUT_FILENO,     1
.equ STDERR_FILENO,     2
