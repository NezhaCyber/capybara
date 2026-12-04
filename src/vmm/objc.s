// objc.s -- the Objective-C runtime, called the way the ABI actually wants it.
//
// There is no compiler here to insert the retain trampolines, register the
// selectors or build the NSStrings, so this file does it by hand. Every entry
// point is a thin tail branch into the runtime except the string and URL
// builders, which need to hold two objects across a call.
//
// Selectors are looked up by name on every use. sel_registerName is a hash
// lookup on an already-inserted selector, roughly a pointer comparison in the
// common case, and caching them would mean a table keyed by string compare --
// more work than the lookup it saves. The strings themselves live in __const
// and are never freed.

.include "sys.inc"

.text

// ---------------------------------------------------------------------------
// id capy_cls(const char *name /x0/)
.globl  _capy_cls
.p2align 2
_capy_cls:
    b       _objc_getClass

// ---------------------------------------------------------------------------
// SEL capy_sel(const char *name /x0/)
.globl  _capy_sel
.p2align 2
_capy_sel:
    b       _sel_registerName

// ---------------------------------------------------------------------------
// id capy_msg(const char *cls /x0/, const char *sel /x1/)
// Class method with no arguments.
.globl  _capy_cls_msg0
.p2align 2
_capy_cls_msg0:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x1
    bl      _objc_getClass
    cbz     x0, 9f
    mov     x19, x0
    mov     x0, x20
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend

9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_nsstring(const char *utf8 /x0/)
// +[NSString stringWithUTF8String:]. NULL input is not passed through; the
// caller checks first, because a NULL here aborts inside the class cluster.
.globl  _capy_nsstring
.p2align 2
_capy_nsstring:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    cbz     x19, 9f

    adrp    x0, L_nsstring@PAGE
    add     x0, x0, L_nsstring@PAGEOFF
    bl      _objc_getClass
    cbz     x0, 9f
    mov     x20, x0

    adrp    x0, L_sel_utf8@PAGE
    add     x0, x0, L_sel_utf8@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x20
    mov     x2, x19
    bl      _objc_msgSend
    b       8f

9:  mov     x0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_nsurl_file(const char *path /x0/)
// +[NSURL fileURLWithPath:]. Used for the kernel image, the initramfs and the
// shared directory.
.globl  _capy_nsurl_file
.p2align 2
_capy_nsurl_file:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    bl      _capy_nsstring
    cbz     x0, 9f
    mov     x19, x0

    adrp    x0, L_nsurl@PAGE
    add     x0, x0, L_nsurl@PAGEOFF
    bl      _objc_getClass
    cbz     x0, 9f
    mov     x20, x0

    adrp    x0, L_sel_fileurl@PAGE
    add     x0, x0, L_sel_fileurl@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x20
    mov     x2, x19
    bl      _objc_msgSend
    b       8f

9:  mov     x0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_nsarray1(id obj /x0/)
// +[NSArray arrayWithObject:]. The device lists on the configuration are all
// one entry each, so there is no need for a general variadic builder.
.globl  _capy_nsarray1
.p2align 2
_capy_nsarray1:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    cbz     x0, 9f
    mov     x19, x0

    adrp    x0, L_nsarray@PAGE
    add     x0, x0, L_nsarray@PAGEOFF
    bl      _objc_getClass
    cbz     x0, 9f
    mov     x20, x0

    adrp    x0, L_sel_array1@PAGE
    add     x0, x0, L_sel_array1@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x20
    mov     x2, x19
    bl      _objc_msgSend
    b       8f

9:  mov     x0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_alloc_init(const char *cls /x0/)
// [[cls alloc] init]. Both classes we build this way (the configuration and the
// entropy device) have a plain init.
.globl  _capy_alloc_init
.p2align 2
_capy_alloc_init:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    bl      _objc_getClass
    cbz     x0, 9f
    mov     x19, x0

    adrp    x0, L_sel_alloc@PAGE
    add     x0, x0, L_sel_alloc@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend
    cbz     x0, 9f
    mov     x19, x0

    adrp    x0, L_sel_init@PAGE
    add     x0, x0, L_sel_init@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend
    b       8f

9:  mov     x0, #0
8:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_alloc_init1(const char *cls /x0/, const char *sel /x1/, id arg /x2/)
// [[cls alloc] initWith<...>:arg]. Covers VZLinuxBootLoader and
// VZVirtioFileSystemDeviceConfiguration, whose designated initialisers both
// take exactly one object.
.globl  _capy_alloc_init1
.p2align 2
_capy_alloc_init1:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     x20, x1
    mov     x21, x2

    bl      _objc_getClass
    cbz     x0, 9f
    mov     x19, x0

    adrp    x0, L_sel_alloc@PAGE
    add     x0, x0, L_sel_alloc@PAGEOFF
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend
    cbz     x0, 9f
    mov     x19, x0

    mov     x0, x20
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    mov     x2, x21
    bl      _objc_msgSend
    b       8f

9:  mov     x0, #0
8:  ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
// uint64_t capy_call_u64(id recv /x0/, const char *sel /x1/, uint64_t v /x2/)
// Setter or getter with one 64-bit argument. Property setters returning void
// leave garbage in x0, which callers ignore.
.globl  _capy_call_u64
.p2align 2
_capy_call_u64:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x2
    mov     x0, x1
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    mov     x2, x20
    bl      _objc_msgSend

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_call1(id recv /x0/, const char *sel /x1/, id arg /x2/)
.globl  _capy_call1
.p2align 2
_capy_call1:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     x20, x2
    mov     x0, x1
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    mov     x2, x20
    bl      _objc_msgSend

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// id capy_call0(id recv /x0/, const char *sel /x1/)
.globl  _capy_call0
.p2align 2
_capy_call0:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    mov     x0, x1
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// void capy_call2(id recv /x0/, const char *sel /x1/, id a /x2/, id b /x3/)
.globl  _capy_call2
.p2align 2
_capy_call2:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]

    mov     x19, x0
    mov     x20, x2
    mov     x21, x3
    mov     x0, x1
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    mov     x2, x20
    mov     x3, x21
    bl      _objc_msgSend

    ldp     x19, x20, [sp, #16]
    ldr     x21, [sp, #32]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// int capy_bool_msg(id recv /x0/, const char *sel /x1/)
// BOOL return in w0.
.globl  _capy_bool_msg
.p2align 2
_capy_bool_msg:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     x19, x0
    mov     x0, x1
    bl      _sel_registerName
    mov     x1, x0
    mov     x0, x19
    bl      _objc_msgSend

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// void capy_retain(id obj /x0/)
.globl  _capy_retain
.p2align 2
_capy_retain:
    b       _objc_retain

// ---------------------------------------------------------------------------
// const char *capy_nserr_desc(id err /x0/)
// -[NSError localizedDescription] as a C string, or NULL. The std::string-free
// path: -[NSString UTF8String] hands back a pointer owned by the string, valid
// as long as the caller holds the NSError.
.globl  _capy_nserr_desc
.p2align 2
_capy_nserr_desc:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]

    cbz     x0, 9f
    adrp    x1, L_sel_locdesc@PAGE
    add     x1, x1, L_sel_locdesc@PAGEOFF
    bl      _capy_call0
    cbz     x0, 9f
    adrp    x1, L_sel_utf8out@PAGE
    add     x1, x1, L_sel_utf8out@PAGEOFF
    bl      _capy_call0
    b       8f
9:  mov     x0, #0
8:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
.section __TEXT,__const
.p2align 3
L_nsstring:       .asciz "NSString"
L_nsurl:          .asciz "NSURL"
L_nsarray:        .asciz "NSArray"
L_sel_utf8:       .asciz "stringWithUTF8String:"
L_sel_fileurl:    .asciz "fileURLWithPath:"
L_sel_array1:     .asciz "arrayWithObject:"
L_sel_alloc:      .asciz "alloc"
L_sel_init:       .asciz "init"
L_sel_locdesc:    .asciz "localizedDescription"
L_sel_utf8out:    .asciz "UTF8String"
