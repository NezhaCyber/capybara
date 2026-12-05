// client.s -- the CLI side of the control socket.
//
// Connect, write one verb, copy the reply to stdout. The daemon closes the
// connection after answering, so EOF is the end of the reply and there is no
// length prefix to parse.

.include "sys.inc"
.include "capy.inc"

.text

// int capy_ctl_probe(void)
// 1 when something is accepting on the control socket. Used by `start` to wait
// for its own daemon and by `status` to tell "not running" from "broken".
.globl  _capy_ctl_probe
.p2align 2
_capy_ctl_probe:
    stp     x29, x30, [sp, #-176]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    bl      _socket
    cmp     w0, #0
    b.lt    .Lprobe_no
    mov     w19, w0

    adrp    x9, _capy_control_sock@PAGE
    add     x9, x9, _capy_control_sock@PAGEOFF
    mov     x0, x9
    add     x1, sp, #32
    bl      _capy_fill_addr
    cbz     x0, .Lprobe_close

    mov     x2, x0                      // addrlen
    mov     w0, w19
    add     x1, sp, #32
    bl      _connect

    mov     w20, w0
    mov     w0, w19
    bl      _close
    cbz     w20, .Lprobe_yes
    b       .Lprobe_no

.Lprobe_close:
    mov     w0, w19
    bl      _close
.Lprobe_no:
    mov     w0, #0
    b       9f
.Lprobe_yes:
    mov     w0, #1
9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #176
    ret

// int capy_ctl(const char *verb /x0/)
// Sends verb + "\n" to the control socket and echoes the reply. Returns 1 on
// success, 0 when the daemon is not there.
.globl  _capy_ctl
.p2align 2
_capy_ctl:
    stp     x29, x30, [sp, #-192]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0

    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    bl      _socket
    cmp     w0, #0
    b.lt    .Lctl_no
    mov     w20, w0

    adrp    x9, _capy_control_sock@PAGE
    add     x9, x9, _capy_control_sock@PAGEOFF
    mov     x0, x9
    add     x1, sp, #48
    bl      _capy_fill_addr
    cbz     x0, .Lctl_close

    mov     x2, x0
    mov     w0, w20
    add     x1, sp, #48
    bl      _connect
    cbnz    w0, .Lctl_close

    mov     x0, x19
    bl      _cb_strlen
    mov     x2, x0
    mov     w0, w20
    mov     x1, x19
    bl      _cb_write_all

    mov     w0, w20
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    mov     x2, #1
    bl      _cb_write_all

    // copy the reply out until EOF
1:  mov     w0, w20
    adrp    x1, _capy_iobuf@PAGE
    add     x1, x1, _capy_iobuf@PAGEOFF
    mov     x2, #CAPY_BUF_BYTES
    bl      _read
    cmp     x0, #0
    b.le    2f
    mov     x21, x0
    mov     w0, #STDOUT_FILENO
    adrp    x1, _capy_iobuf@PAGE
    add     x1, x1, _capy_iobuf@PAGEOFF
    mov     x2, x21
    bl      _cb_write_all
    b       1b

2:  mov     w0, w20
    bl      _close
    mov     w0, #1
    b       9f

.Lctl_close:
    mov     w0, w20
    bl      _close
.Lctl_no:
    mov     w0, #0
9:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #192
    ret

// int capy_ctl_capture(const char *verb /x0/, char *buf /x1/, size_t cap /x2/)
// Same as capy_ctl, but the reply lands in buf instead of stdout. Returns 0 on
// success. Used by `start` to ask whether the guest actually came up.
.globl  _capy_ctl_capture
.p2align 2
_capy_ctl_capture:
    stp     x29, x30, [sp, #-192]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #160]

    mov     x19, x0
    mov     x20, x1
    mov     x21, x2

    mov     w0, #AF_UNIX
    mov     w1, #SOCK_STREAM
    mov     w2, #0
    bl      _socket
    cmp     w0, #0
    b.lt    .Lcap_fail
    mov     w22, w0

    adrp    x9, _capy_control_sock@PAGE
    add     x9, x9, _capy_control_sock@PAGEOFF
    mov     x0, x9
    add     x1, sp, #48
    bl      _capy_fill_addr
    cbz     x0, .Lcap_close

    mov     x2, x0
    mov     w0, w22
    add     x1, sp, #48
    bl      _connect
    cbnz    w0, .Lcap_close

    mov     x0, x19
    bl      _cb_strlen
    mov     x2, x0
    mov     w0, w22
    mov     x1, x19
    bl      _cb_write_all

    mov     w0, w22
    adrp    x1, L_nl@PAGE
    add     x1, x1, L_nl@PAGEOFF
    mov     x2, #1
    bl      _cb_write_all

    // the daemon writes one field per write, so read until EOF
    mov     x23, #0
.Lcap_read:
    sub     x2, x21, x23
    sub     x2, x2, #1
    cbz     x2, .Lcap_read_done
    mov     w0, w22
    add     x1, x20, x23
    bl      _read
    cmp     x0, #0
    b.le    .Lcap_read_done
    add     x23, x23, x0
    b       .Lcap_read

.Lcap_read_done:
    mov     w0, w22
    bl      _close

    cbz     x23, .Lcap_fail
    strb    wzr, [x20, x23]

    mov     w0, #0
    b       9f

.Lcap_close:
    mov     w0, w22
    bl      _close
.Lcap_fail:
    mov     w0, #-1

9:  ldr     x23, [sp, #160]
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #192
    ret

// int capy_wait_ready(int tries /w0/)
// Polls the control socket every millisecond. The daemon binds it before
// booting the VM, so this is normally two or three iterations and a start
// command never pays a 50 ms frame just to notice its own daemon.
.globl  _capy_wait_ready
.p2align 2
_capy_wait_ready:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     w19, w0
1:  cbz     w19, 2f
    bl      _capy_ctl_probe
    cbnz    w0, 3f
    mov     w0, #1000
    bl      _usleep
    sub     w19, w19, #1
    b       1b

2:  mov     w0, #0
    b       9f
3:  mov     w0, #1
9:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// Builds a sockaddr_un for path at [sp+32] area handed in by the caller.
//
// size_t capy_fill_addr(const char *path /x0/, struct sockaddr_un *out /x1/)
// Returns the addrlen needed by connect(2)/bind(2), or 0 when the path does
// not fit.
.globl  _capy_fill_addr
.p2align 2
_capy_fill_addr:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x1

    mov     x0, x19
    bl      _cb_strlen
    cmp     x0, #(SU_PATH_MAX - 1)
    b.hi    .Lfa_no

    // zero the whole struct first
    mov     x0, x20
    mov     w1, #0
    mov     x2, #SU_SIZE
    bl      _cb_memset

    mov     w9, #AF_UNIX
    strb    w9, [x20, #SU_FAMILY]

    add     x0, x20, #SU_PATH
    mov     x1, x19
    mov     x2, #(SU_PATH_MAX - 1)
    bl      _cb_strlcpy

    mov     x0, x19
    bl      _cb_strlen
    add     x0, x0, #(SU_PATH + 1)
    mov     x9, x0
    strb    w9, [x20, #SU_LEN]
    b       9f

.Lfa_no:
    mov     x0, #0
9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void capy_pretty(const char *buf /x0/, size_t len /x1/)
// Re-renders key=value lines as an aligned "label : value" table. Lines without
// an equals sign pass through. The daemon keeps one wire format; this is only
// the human-facing rendering for status, ps and stat. Keys are tinted on a
// terminal; redirected output stays plain, so scripts and test greps keep
// seeing the same bytes.
.globl  _capy_pretty
.p2align 2
_capy_pretty:
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    str     x25, [sp, #64]

    mov     x19, x0
    add     x20, x0, x1

    mov     w0, #STDOUT_FILENO
    bl      _isatty
    mov     w25, w0

.Lpp_loop:
    cmp     x19, x20
    b.hs    .Lpp_done

    mov     x21, x19
1:  cmp     x21, x20
    b.hs    2f
    ldrb    w9, [x21]
    cmp     w9, #10
    b.eq    2f
    add     x21, x21, #1
    b       1b

2:  mov     x22, x19
3:  cmp     x22, x21
    b.hs    .Lpp_raw
    ldrb    w9, [x22]
    cmp     w9, #61                     // '='
    b.eq    .Lpp_kv
    add     x22, x22, #1
    b       3b

.Lpp_raw:
    mov     x0, x19
    sub     x1, x21, x19
    bl      _cb_out_n
    b       .Lpp_advance

.Lpp_kv:
    cbz     w25, .Lpp_key
    adrp    x0, L_pp_key@PAGE
    add     x0, x0, L_pp_key@PAGEOFF
    bl      _cb_out
.Lpp_key:
    mov     x0, x19
    sub     x1, x22, x19
    bl      _cb_out_n
    cbz     w25, .Lpp_pad
    adrp    x0, L_pp_reset@PAGE
    add     x0, x0, L_pp_reset@PAGEOFF
    bl      _cb_out

.Lpp_pad:
    sub     x23, x22, x19
    mov     x24, #14
    cmp     x23, x24
    b.hs    .Lpp_colon
    sub     x24, x24, x23
.Lpp_pad_loop:
    cbz     x24, .Lpp_colon
    adrp    x0, L_pp_space@PAGE
    add     x0, x0, L_pp_space@PAGEOFF
    mov     x1, #1
    bl      _cb_out_n
    sub     x24, x24, #1
    b       .Lpp_pad_loop

.Lpp_colon:
    adrp    x0, L_pp_colon@PAGE
    add     x0, x0, L_pp_colon@PAGEOFF
    mov     x1, #2
    bl      _cb_out_n

    add     x0, x22, #1
    sub     x1, x21, x0
    bl      _cb_out_n

.Lpp_advance:
    adrp    x0, L_pp_nl@PAGE
    add     x0, x0, L_pp_nl@PAGEOFF
    mov     x1, #1
    bl      _cb_out_n
    add     x19, x21, #1
    b       .Lpp_loop

.Lpp_done:
    ldr     x25, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret


.section __TEXT,__const
.p2align 3
L_nl:   .asciz "\n"
L_pp_nl: .asciz "\n"
L_pp_space: .asciz " "
L_pp_colon: .asciz ": "
L_pp_key:   .asciz "\033[2;36m"
L_pp_reset: .asciz "\033[0m"


.bss
.p2align 4
_capy_iobuf:    .space CAPY_BUF_BYTES
.globl  _capy_pretty_buf
_capy_pretty_buf: .space CAPY_BUF_BYTES
