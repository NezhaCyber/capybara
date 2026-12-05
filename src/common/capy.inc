// capy.inc -- Capybara's own numeric constants.
//
// Path strings are not in here. `.equ NAME, "text"` makes the integrated
// assembler emit the text as a symbol in every object that includes the file,
// which shows up as junk locals and trips lc_dysymtab checks at link time.
// The literals live in src/sys/paths.s and are declared extern where needed.
//
// Paths under $HOME, which the CLI resolves once with getenv(3) into
// _capy_home. The proxy and the VMM never look at the environment again; they
// only see the expanded buffer. The Docker CLI is pointed at
//   unix://$HOME/.capybara/docker.sock

.equ CAPY_HOME_MAX,     1024

// vsock port the guest relay listens on. 2375 is the convention people already
// expect from dockerd -H tcp://0.0.0.0:2375, and guest/init.s binds it unless
// the kernel command line says otherwise.
.equ CAPY_VSOCK_PORT,   2375
.equ CAPY_VSOCK_PORT_ALT, 1024

// virtiofs tag, matched by the mount(2) call in guest/init.s
.equ CAPY_FS_TAG_LEN,   8

// Buffer geometry. One ring per direction per connection, handed out from a
// static pool so the proxy never calls malloc after startup.
.equ CAPY_RING_BYTES,   32768           // power of two; ring indices are masked
.equ CAPY_RING_MASK,    32767
.equ CAPY_POOL_CONNS,   16              // concurrent proxied sockets
.equ CAPY_BUF_BYTES,    4096            // scratch for control replies

// connection table entry size, see src/net/proxy.s for the field order
.equ CAPY_CONN_SIZE,    64

// Control protocol: line oriented, newline terminated, uppercase verbs.
.equ CAPY_CMD_MAX,      64

// VM lifecycle. Stored as a 32-bit word in _capy_vm_state so the dispatch
// queue thread and the kqueue thread hand it back and forth without a lock;
// only naturally aligned 32-bit accesses touch it.
.equ VM_STATE_IDLE,     0
.equ VM_STATE_STARTING, 1
.equ VM_STATE_RUNNING,  2
.equ VM_STATE_STOPPING, 3
.equ VM_STATE_STOPPED,  4
.equ VM_STATE_FAILED,   5

// Guest defaults, overridable from the CLI.
.equ DEFAULT_CPUS,      4
.equ DEFAULT_MEM_MB,    8192

// CLI buffer sizes
.equ ARGS_MAX,          32

// QA throughput run: large enough to be stable, small enough to finish fast.
.equ BENCH_BYTES,       16777216
.equ BENCH_CHUNK,       1024
