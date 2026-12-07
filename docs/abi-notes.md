# ARM64 ABI Notes

Implementation details specific to Darwin AArch64 (`arm64-apple-darwin`) and Linux AArch64 (`aarch64-unknown-linux-gnu`) that affect assembly code in this repository.

## Variadic Arguments Go on the Stack (Darwin)

Apple's arm64 ABI passes all variadic arguments on the stack rather than in general-purpose registers. Both `fcntl` and `open` are variadic on macOS.

Passing the third argument in `x2` is incorrect:

```asm
    mov     x2, #O_NONBLOCK     // wrong: fcntl reads the 3rd arg from [sp]
    bl      _fcntl
```

`fcntl` reads whatever happens to sit at `[sp]` and may return success while leaving the descriptor blocking. Match clang's calling sequence with a valid frame record:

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

Omitting the `x29`/`x30` frame record can trigger `SIGILL` during dynamic lazy binding. All variadic wrappers live in `src/sys/libc.s`.

## `___error` Returns a Pointer

On Darwin, `errno` is accessed via:

```c
int *___error(void);
```

Dereference the returned pointer instead of returning `x0` directly:

```asm
_cb_errno:
    stp     x29, x30, [sp, #-16]!
    bl      ___error
    ldr     w0, [x0]
    ldp     x29, x30, [sp], #16
    ret
```

## Imported Data Needs the GOT

`adrp`/`add` works only for symbols defined within the same linked image. Data symbols imported from external dylibs must be loaded via the GOT:

```asm
    adrp    x21, __NSConcreteGlobalBlock@GOTPAGE
    ldr     x21, [x21, __NSConcreteGlobalBlock@GOTPAGEOFF]
```

Note the double leading underscore: the C symbol `_NSConcreteGlobalBlock` has Mach-O symbol name `__NSConcreteGlobalBlock`.

## Pointer Tables Must Live in `__DATA,__const`

Placing address tables in `__TEXT,__const` fails at link time with `Found illegal text-relocations` because dyld cannot apply rebases to read-only text pages:

```asm
.section __DATA,__const
L_state_tab:
    .quad L_s_idle
    .quad L_s_running
```

The string literals themselves can remain in `__TEXT,__const`.

## Avoid String `.equ` Definitions

Writing `.equ CAPY_DIR, ".capybara"` causes Apple's integrated assembler to emit an absolute symbol per object file, producing `ld: warning: '...o' has malformed LC_DYSYMTAB`. Use `.equ` for numeric constants only and place string constants behind labels in `.s` files.

## Static Objective-C Global Blocks

Objective-C block ABI structures:

```text
struct Block_layout        isa @0, flags @8, reserved @12, invoke @16,
                           descriptor @24                       (32 bytes)
struct Block_descriptor    reserved @0, size @8, copy @16, dispose @24
```

Setting `flags` to `BLOCK_IS_GLOBAL` (`0x10000000`) causes `_Block_copy` to return the block pointer unchanged, allowing static blocks in `.bss` with no heap allocation or copy/dispose helpers.

For `connectToPort:` completion handlers, capybara stores one 32-byte block per proxy slot in a contiguous array (`_capy_blocks`) and recovers the slot index from the block's own address (`x0`):

```asm
    adrp    x9, _capy_blocks@PAGE
    add     x9, x9, _capy_blocks@PAGEOFF
    sub     x10, x0, x9
    lsr     x19, x10, #5        // slot index = (block_ptr - base) / 32
```

## Class Receivers Require `objc_getClass`

`objc_msgSend` dereferences the first word of its receiver (`x0`) as an `isa` pointer. Passing a C string such as `"VZVirtualMachine"` directly to `objc_msgSend` crashes inside `objc_msgSend`. Always resolve class objects with `objc_getClass` first (wrapped by `capy_cls_msg0` in `src/vmm/objc.s`).

## Darwin vs. Linux Layout and Syscall Differences

| Item | Darwin (arm64) | Linux (aarch64) |
| --- | --- | --- |
| `sockaddr_un` | `sun_len` @0, `sun_family` @1, `sun_path` @2 | `sun_family` @0, `sun_path` @2 |
| `bind` addrlen | `2 + strlen(path) + 1` | `2 + strlen(path) + 1` |
| `struct kevent` | 64 bytes (`ext[4]` at offset 32) | N/A |
| Syscall convention | `svc #0x80` (called via `libSystem`) | `svc #0`, syscall number in `x8` |
| Directory creation | `mkdir` | `mkdirat` (syscall 34; no `mkdir`) |

On Darwin, `sun_len` is the total socket address length (excluding any extra count for itself).

## Callee-Saved Registers and Stack Alignment

- `x19`–`x28` and `d8`–`d15` are callee-saved; `x0`–`x18` are caller-saved. Every function that uses `x19`–`x28` across a `bl` must save and restore them.
- `sp` must remain 16-byte aligned at every `bl`.

## Linux ARM64 Guest Details (`guest/init.s`)

- Uses generic `asm-generic/unistd.h` syscall numbers (`read` 63, `write` 64, `mount` 40, `socket` 198, `clone` 220).
- `clone` with `SIGCHLD` and without `CLONE_VM` behaves like `fork()`; both parent and child paths check the return value (`0` in child).
- `struct sockaddr_vm`: `family` (`u16` @0), `reserved1` (`u16` @2), `port` (`u32` @4), `cid` (`u32` @8). Port bytes are stored in network byte order (`rev` before storing).
- Relay child processes must call `exit` (93) rather than `exit_group` (94) so terminating a relay does not exit PID 1.
