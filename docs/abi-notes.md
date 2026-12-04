# arm64 ABI notes

Things that cost time while writing this, recorded so they cost it once. All of
them are silent at build time and several are silent at run time too.

## Variadic arguments go on the stack

Apple's arm64 variant puts every variadic argument on the stack, not in
registers. `fcntl` and `open` are both variadic.

```asm
    mov     x2, #O_NONBLOCK     // wrong: fcntl never looks at x2
    bl      _fcntl
```

is not miscompiled, it is *obeyed*. `fcntl` reads the third argument from the
stack, finds whatever was there, and returns success. The socket stays blocking
and the proxy wedges later, somewhere unrelated.

The correct shape, which is what clang itself emits:

```asm
    sub     sp, sp, #32
    stp     x29, x30, [sp, #16]
    add     x29, sp, #16
    mov     x8, x2
    str     x8, [sp]            // variadic slot at [sp]
    bl      _fcntl
    ldp     x29, x30, [sp, #16]
    add     sp, sp, #32
    ret
```

The frame record is not optional. A bare `sub sp, sp, #16` / `str` / `bl` /
`add sp` / `ret` faulted with SIGILL on the instruction after the call, inside
the lazy-binding path. See `src/sys/libc.s`.

## `___error` returns a pointer

```c
int *___error(void);
```

so errno is a load, not a tail branch:

```asm
_cb_errno:
    stp     x29, x30, [sp, #-16]!
    bl      ___error
    ldr     w0, [x0]
    ldp     x29, x30, [sp], #16
    ret
```

The first version did `b ___error` and compared the low half of a pointer
against `EEXIST`. Every `mkdir` that returned EEXIST looked like a fatal error.

## Imported data needs the GOT

`adrp`/`add` addresses a symbol at link time, which only works for symbols
defined in the image being linked. For data in another dylib:

```asm
    adrp    x21, __NSConcreteGlobalBlock@GOTPAGE
    ldr     x21, [x21, __NSConcreteGlobalBlock@GOTPAGEOFF]
```

Note the double underscore: the Mach-O symbol is `__NSConcreteGlobalBlock`
(leading underscore for C symbol `_NSConcreteGlobalBlock`). Writing
`_NSConcreteGlobalBlock` in assembly asks for a symbol that does not exist and
the linker reports it as undefined.

## Pointer tables cannot live in `__TEXT`

```asm
.section __TEXT,__const
L_state_tab:
    .quad L_s_idle
    .quad L_s_running
```

`ld` rejects this with `Found illegal text-relocations`: a pointer to text is a
rebase the dynamic loader cannot apply to a read-only page. The strings can stay
in `__TEXT,__const`; the table goes in `__DATA,__const`.

## `.equ NAME, "string"` emits a symbol

```asm
.equ CAPY_DIR, ".capybara"
```

The integrated assembler emits the string as an absolute symbol in every object
that includes the file. The result is junk locals in `nm`, and a symbol table
that disagrees with `LC_DYSYMTAB`:

```
ld: warning: '...o' has malformed LC_DYSYMTAB
```

Numeric `.equ` is fine. String constants belong in a `.s` file behind a label.

## Blocks, by hand

```
struct Block_layout        isa 0, flags 8, reserved 12, invoke 16,
                           descriptor 24                    32 bytes
struct Block_descriptor    reserved 0, size 8, copy 16, dispose 24
```

`flags` carries `BLOCK_IS_GLOBAL` (`0x10000000`). The runtime checks that bit in
`_Block_copy` and returns the block unchanged, which is what makes a static
block in `.bss` legal: no copy helper, no heap and no captured context.

The completion block for `connectToPort:` needs to know which proxy slot it
belongs to. Rather than capture anything, the slot is recovered from the block's
own address, because the blocks live in a fixed-stride array:

```asm
    adrp    x9, _capy_blocks@PAGE
    add     x9, x9, _capy_blocks@PAGEOFF
    sub     x10, x0, x9
    lsr     x19, x10, #5        // slot index
```

## A class is not its name

```asm
    adrp    x0, L_cls_vm@PAGE       // string "VZVirtualMachine"
    bl      _capy_call0             // sends to the *string*
```

`objc_msgSend` reads the first word of the receiver as an `isa`. On a C string
that word is text, and the crash lands inside `objc_msgSend + 32` with an
address that looks like ASCII. Class methods must go through `objc_getClass`
first; `capy_cls_msg0` exists for exactly this.

## Struct layouts that differ from Linux

| | Darwin | Linux |
| --- | --- | --- |
| `sockaddr_un` | `sun_len` 0, `sun_family` 1, `sun_path` 2 | `sun_family` 0, `sun_path` 2 |
| `bind` length | includes `sun_len`, so `2 + len + 1` | `2 + len + 1` |
| `kevent` | 64 bytes, `ext[4]` at 32 | n/a |
| syscall | `svc #0x80` (via libSystem) | `svc #0`, number in `x8` |
| `mkdir` | exists | does not; use `mkdirat` (34) |

Darwin's `sun_len` counts the whole address and does not include itself.

## Registers

`x19`-`x28` and `d8`-`d15` survive a call; `x0`-`x18` do not. Every function in
this tree that holds a value across a `bl` saves it first — and the corollary
that bit twice: a helper that keeps something in `x21`/`x22` must save those too,
even if it looks short.

`sp` stays 16-byte aligned at every `bl`.

## Guest side, arm64 Linux

* syscall numbers are the generic `asm-generic/unistd.h` set: `write` 64,
  `read` 63, `socket` 198, `mount` 40, `clone` 220.
* `clone` with `SIGCHLD` and no `CLONE_VM` is `fork`; both return paths need
  distinct handling for the zero case.
* `struct sockaddr_vm` is `family u16 @0`, `reserved1 u16 @2`, `port u32 @4`,
  `cid u32 @8`, and the port is network byte order — `rev` after loading it.
* `rt_sigreturn` and friends are irrelevant here, but `exit` (93) versus
  `exit_group` (94) is not: a relay child must use `exit` or it takes the init
  down with it.
