// main.s -- the MCP server: a JSON-RPC 2.0 peer on stdin and stdout.
//
// One object per line, which is the stdio transport MCP specifies. The loop is
// deliberately synchronous: read a line, answer it, flush, read the next. A
// client that pipelines two requests gets two replies in order, and nothing
// here has to reason about overlap.
//
// The server owns no state beyond the path to the capybara binary. Every tool
// call is a child process that runs the real CLI and returns whatever it
// printed, so the answer to "what does capybara say" cannot drift from what
// capybara says. That is also why this binary links no framework: it cannot
// break the daemon it is driving.
//
// Buffers: one .bss line buffer, the output buffer in json.s, and one capture
// buffer for child output. Nothing is allocated in the loop.

.include "sys.inc"
.include "mcp/mcp.inc"

.equ PATH_MAX,          1024
.equ TOK_MAX,           128
.equ DEFAULT_LOG_LINES, 80
.equ LOG_TAIL_BYTES,    32768

.text

// ---------------------------------------------------------------------------
// startup

.globl  _main
.p2align 2
_main:
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     w19, w0                     // argc
    mov     x20, x1                     // argv

    // A client that closes the pipe mid-reply should give us EPIPE, not a
    // signal: the server has to survive its own reader going away.
    mov     w0, #SIGPIPE
    mov     w1, #SIG_IGN
    bl      _signal

    // Defaults first, so every branch below can assume both paths exist.
    adrp    x0, _mcp_self@PAGE
    add     x0, x0, _mcp_self@PAGEOFF
    adrp    x1, L_self_default@PAGE
    add     x1, x1, L_self_default@PAGEOFF
    mov     x2, #PATH_MAX
    bl      _cb_strlcpy

    cbz     x20, 1f
    ldr     x0, [x20]
    cbz     x0, 1f
    bl      _mcp_find_self
1:  bl      _mcp_locate_capybara

    cmp     w19, #2
    b.lt    .Lserve

    ldr     x21, [x20, #8]

    mov     x0, x21
    adrp    x1, L_flag_help@PAGE
    add     x1, x1, L_flag_help@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lhelp

    mov     x0, x21
    adrp    x1, L_flag_version@PAGE
    add     x1, x1, L_flag_version@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lversion

    mov     x0, x21
    adrp    x1, L_flag_config@PAGE
    add     x1, x1, L_flag_config@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lprint_config

    adrp    x0, L_err_flag@PAGE
    add     x0, x0, L_err_flag@PAGEOFF
    bl      _mcp_say_err
    mov     w0, #2
    b       .Lexit

.Lhelp:
    adrp    x0, _mcp_help@PAGE
    add     x0, x0, _mcp_help@PAGEOFF
    bl      _mcp_say
    mov     w0, #0
    b       .Lexit

.Lversion:
    adrp    x0, L_v_prefix@PAGE
    add     x0, x0, L_v_prefix@PAGEOFF
    bl      _mcp_say
    adrp    x0, _mcp_version_str@PAGE
    add     x0, x0, _mcp_version_str@PAGEOFF
    bl      _mcp_say
    adrp    x0, L_nl@PAGE
    add     x0, x0, L_nl@PAGEOFF
    bl      _mcp_say
    mov     w0, #0
    b       .Lexit

    // The snippet a client needs, with this binary's real path. Printing it
    // beats documenting it: the path is the part people get wrong.
.Lprint_config:
    mov     w0, #1
    adrp    x1, L_cfg_head@PAGE
    add     x1, x1, L_cfg_head@PAGEOFF
    mov     x2, #L_cfg_head_len
    bl      _mcp_write_all

    adrp    x0, _mcp_self@PAGE
    add     x0, x0, _mcp_self@PAGEOFF
    bl      _mcp_say

    mov     w0, #1
    adrp    x1, L_cfg_tail@PAGE
    add     x1, x1, L_cfg_tail@PAGEOFF
    mov     x2, #L_cfg_tail_len
    bl      _mcp_write_all
    mov     w0, #0
    b       .Lexit

.Lserve:
    bl      _mcp_loop
    mov     w0, #0

.Lexit:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #96
    ret

// ---------------------------------------------------------------------------
// locating things

// void mcp_find_self(const char *argv0 /x0/)
// realpath(argv[0]) into _mcp_self, for --print-config. Falls back to the
// literal argv[0] when realpath refuses, which still beats printing nothing.
.globl  _mcp_find_self
.p2align 2
_mcp_find_self:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    mov     x19, x0

    adrp    x1, _mcp_self@PAGE
    add     x1, x1, _mcp_self@PAGEOFF
    bl      _realpath
    cbnz    x0, 1f

    adrp    x0, _mcp_self@PAGE
    add     x0, x0, _mcp_self@PAGEOFF
    mov     x1, x19
    mov     x2, #PATH_MAX
    bl      _cb_strlcpy
1:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void mcp_locate_capybara(void)
// $CAPYBARA_BIN, then the directory this executable sits in, then bare
// "capybara" so execvp can search PATH. The middle case is the whole setup
// story: install both binaries in the same prefix and nothing is configured.
.globl  _mcp_locate_capybara
.p2align 2
_mcp_locate_capybara:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    adrp    x0, L_env_bin@PAGE
    add     x0, x0, L_env_bin@PAGEOFF
    bl      _getenv
    cbz     x0, 1f
    mov     x19, x0
    mov     x0, x19
    mov     w1, #X_OK
    bl      _access
    cbnz    w0, 1f
    adrp    x0, _mcp_bin@PAGE
    add     x0, x0, _mcp_bin@PAGEOFF
    mov     x1, x19
    mov     x2, #PATH_MAX
    bl      _cb_strlcpy
    b       .Lloc_done

    // sibling: everything up to and including the last '/' in _mcp_self
1:  adrp    x19, _mcp_self@PAGE
    add     x19, x19, _mcp_self@PAGEOFF
    mov     x20, #0
2:  ldrb    w10, [x19, x20]
    cbz     w10, 3f
    add     x20, x20, #1
    b       2b

3:  mov     x21, x20                     // length before the file name
4:  cbz     x21, .Lloc_bare
    sub     x21, x21, #1
    ldrb    w10, [x19, x21]
    cmp     w10, #47                     // '/'
    b.ne    4b

    // clamp an absurd argv[0] before it is used as a prefix
    mov     x9, #(PATH_MAX - 32)
    cmp     x20, x9
    b.ls    5f
    mov     x20, x9
5:
    adrp    x22, _mcp_tmp@PAGE
    add     x22, x22, _mcp_tmp@PAGEOFF
    mov     x0, x22
    mov     x1, x19
    mov     x2, x20
    bl      _cb_memcpy

    add     x9, x22, x21
    add     x9, x9, #1                   // just past the '/'
    mov     x0, x9
    adrp    x1, L_capybara_name@PAGE
    add     x1, x1, L_capybara_name@PAGEOFF
    mov     x2, #16
    bl      _cb_strlcpy

    mov     x0, x22
    mov     w1, #X_OK
    bl      _access
    cbnz    w0, .Lloc_bare

    adrp    x0, _mcp_bin@PAGE
    add     x0, x0, _mcp_bin@PAGEOFF
    mov     x1, x22
    mov     x2, #PATH_MAX
    bl      _cb_strlcpy
    b       .Lloc_done

.Lloc_bare:
    adrp    x0, _mcp_bin@PAGE
    add     x0, x0, _mcp_bin@PAGEOFF
    adrp    x1, L_capybara_name@PAGE
    add     x1, x1, L_capybara_name@PAGEOFF
    mov     x2, #16
    bl      _cb_strlcpy

.Lloc_done:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// ---------------------------------------------------------------------------
// the loop

// void mcp_loop(void)
.globl  _mcp_loop
.p2align 2
_mcp_loop:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

1:  adrp    x9, ___stdinp@GOTPAGE
    ldr     x9, [x9, ___stdinp@GOTPAGEOFF]
    ldr     x2, [x9]

    adrp    x0, _mcp_in@PAGE
    add     x0, x0, _mcp_in@PAGEOFF
    mov     x1, #MCP_LINE_MAX
    bl      _fgets
    cbz     x0, 2f

    adrp    x0, _mcp_in@PAGE
    add     x0, x0, _mcp_in@PAGEOFF
    bl      _mcp_handle
    b       1b

2:  ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------------------
// one message

// void mcp_handle(char *line /x0/)
.globl  _mcp_handle
.p2align 2
_mcp_handle:
    stp     x29, x30, [sp, #-128]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     x19, x0

    // a blank line is not a request; leading whitespace is skipped rather
    // than treated as one, because a pretty-printed line is still a line
1:  ldrb    w9, [x19]
    cmp     w9, #32
    b.eq    2f
    cmp     w9, #9
    b.ne    3f
2:  add     x19, x19, #1
    b       1b
3:  cbz     w9, .Lh_done
    cmp     w9, #10
    b.eq    .Lh_done
    cmp     w9, #13
    b.eq    .Lh_done

    bl      _mcp_reset

    adrp    x0, _mcp_idtok@PAGE
    add     x0, x0, _mcp_idtok@PAGEOFF
    mov     x1, #TOK_MAX
    mov     x2, x19
    adrp    x3, L_key_id@PAGE
    add     x3, x3, L_key_id@PAGEOFF
    bl      _mcp_field_raw
    cbz     x0, 1f
    adrp    x9, _mcp_idlen@PAGE
    add     x9, x9, _mcp_idlen@PAGEOFF
    str     x0, [x9]
    b       2f
1:  adrp    x9, _mcp_idtok@PAGE
    add     x9, x9, _mcp_idtok@PAGEOFF
    adrp    x10, L_null@PAGE
    add     x10, x10, L_null@PAGEOFF
    ldrb    w11, [x10]
    strb    w11, [x9]
    ldrb    w11, [x10, #1]
    strb    w11, [x9, #1]
    ldrb    w11, [x10, #2]
    strb    w11, [x9, #2]
    ldrb    w11, [x10, #3]
    strb    w11, [x9, #3]
    adrp    x9, _mcp_idlen@PAGE
    add     x9, x9, _mcp_idlen@PAGEOFF
    mov     x10, #4
    str     x10, [x9]
2:
    adrp    x0, _mcp_method@PAGE
    add     x0, x0, _mcp_method@PAGEOFF
    mov     x1, #TOK_MAX
    mov     x2, x19
    adrp    x3, L_key_method@PAGE
    add     x3, x3, L_key_method@PAGEOFF
    bl      _mcp_field
    mov     x20, x0

    adrp    x9, _mcp_method@PAGE
    add     x9, x9, _mcp_method@PAGEOFF

    cbz     x20, .Lh_malformed

    // notifications are answered with silence
    mov     x0, x9
    adrp    x1, L_m_notif@PAGE
    add     x1, x1, L_m_notif@PAGEOFF
    mov     x2, #14
    bl      _cb_strncmp_n
    cbz     w0, .Lh_done

    mov     x0, x9
    adrp    x1, L_m_initialize@PAGE
    add     x1, x1, L_m_initialize@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_initialize

    mov     x0, x9
    adrp    x1, L_m_ping@PAGE
    add     x1, x1, L_m_ping@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_ping

    mov     x0, x9
    adrp    x1, L_m_tools_list@PAGE
    add     x1, x1, L_m_tools_list@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_tools_list

    mov     x0, x9
    adrp    x1, L_m_tools_call@PAGE
    add     x1, x1, L_m_tools_call@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_tools_call

    mov     x0, x9
    adrp    x1, L_m_prompts_list@PAGE
    add     x1, x1, L_m_prompts_list@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_prompts_list

    mov     x0, x9
    adrp    x1, L_m_prompts_get@PAGE
    add     x1, x1, L_m_prompts_get@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_prompts_get

    mov     x0, x9
    adrp    x1, L_m_res_list@PAGE
    add     x1, x1, L_m_res_list@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_resources_list

    mov     x0, x9
    adrp    x1, L_m_res_read@PAGE
    add     x1, x1, L_m_res_read@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_resources_read

    adrp    x0, L_msg_nomethod@PAGE
    add     x0, x0, L_msg_nomethod@PAGEOFF
    mov     w1, #RPC_METHOD
    bl      _mcp_error
    b       .Lh_done

.Lh_malformed:
    adrp    x0, L_msg_badreq@PAGE
    add     x0, x0, L_msg_badreq@PAGEOFF
    mov     w1, #RPC_INVALID
    bl      _mcp_error
    b       .Lh_done

.Lh_ping:
    bl      _mcp_reply_open
    adrp    x0, L_empty_obj@PAGE
    add     x0, x0, L_empty_obj@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

.Lh_initialize:
    bl      _mcp_reply_open
    adrp    x0, L_init_body@PAGE
    add     x0, x0, L_init_body@PAGEOFF
    bl      _mcp_put
    adrp    x0, _mcp_version_str@PAGE
    add     x0, x0, _mcp_version_str@PAGEOFF
    bl      _mcp_put
    adrp    x0, L_init_tail@PAGE
    add     x0, x0, L_init_tail@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

.Lh_tools_list:
    bl      _mcp_reply_open
    adrp    x0, _mcp_txt_tools@PAGE
    add     x0, x0, _mcp_txt_tools@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

.Lh_prompts_list:
    bl      _mcp_reply_open
    adrp    x0, _mcp_txt_prompts@PAGE
    add     x0, x0, _mcp_txt_prompts@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

.Lh_resources_list:
    bl      _mcp_reply_open
    adrp    x0, _mcp_txt_resources@PAGE
    add     x0, x0, _mcp_txt_resources@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

    // prompts/get -- the name under params selects one of three bodies
.Lh_prompts_get:
    mov     x0, x19
    bl      _mcp_params_ptr
    cbz     x0, .Lh_badparams
    mov     x2, x0
    adrp    x0, _mcp_name@PAGE
    add     x0, x0, _mcp_name@PAGEOFF
    mov     x1, #TOK_MAX
    adrp    x3, L_key_name@PAGE
    add     x3, x3, L_key_name@PAGEOFF
    bl      _mcp_field
    cbz     x0, .Lh_badparams

    adrp    x9, _mcp_name@PAGE
    add     x9, x9, _mcp_name@PAGEOFF

    mov     x0, x9
    adrp    x1, L_n_setup@PAGE
    add     x1, x1, L_n_setup@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_prompt_setup

    mov     x0, x9
    adrp    x1, L_n_trouble@PAGE
    add     x1, x1, L_n_trouble@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_prompt_trouble

    mov     x0, x9
    adrp    x1, L_n_size@PAGE
    add     x1, x1, L_n_size@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_prompt_size

    adrp    x0, L_msg_noprompt@PAGE
    add     x0, x0, L_msg_noprompt@PAGEOFF
    mov     w1, #RPC_PARAMS
    bl      _mcp_error
    b       .Lh_done

.Lh_prompt_setup:
    adrp    x10, _mcp_prompt_setup@PAGE
    add     x10, x10, _mcp_prompt_setup@PAGEOFF
    adrp    x11, L_desc_setup@PAGE
    add     x11, x11, L_desc_setup@PAGEOFF
    b       .Lh_prompt_render

.Lh_prompt_trouble:
    adrp    x10, _mcp_prompt_trouble@PAGE
    add     x10, x10, _mcp_prompt_trouble@PAGEOFF
    adrp    x11, L_desc_trouble@PAGE
    add     x11, x11, L_desc_trouble@PAGEOFF
    b       .Lh_prompt_render

.Lh_prompt_size:
    adrp    x10, _mcp_prompt_size@PAGE
    add     x10, x10, _mcp_prompt_size@PAGEOFF
    adrp    x11, L_desc_size@PAGE
    add     x11, x11, L_desc_size@PAGEOFF

.Lh_prompt_render:
    stp     x10, x11, [sp, #64]

    bl      _mcp_reply_open
    adrp    x0, L_prompt_head@PAGE
    add     x0, x0, L_prompt_head@PAGEOFF
    bl      _mcp_put
    ldr     x0, [sp, #72]                // description
    bl      _mcp_put_escaped
    adrp    x0, L_prompt_mid@PAGE
    add     x0, x0, L_prompt_mid@PAGEOFF
    bl      _mcp_put
    ldr     x0, [sp, #64]                // body
    bl      _mcp_put_escaped
    adrp    x0, L_prompt_tail@PAGE
    add     x0, x0, L_prompt_tail@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

    // resources/read -- the uri under params selects one of four bodies
.Lh_resources_read:
    mov     x0, x19
    bl      _mcp_params_ptr
    cbz     x0, .Lh_badparams
    mov     x2, x0
    adrp    x0, _mcp_name@PAGE
    add     x0, x0, _mcp_name@PAGEOFF
    mov     x1, #TOK_MAX
    adrp    x3, L_key_uri@PAGE
    add     x3, x3, L_key_uri@PAGEOFF
    bl      _mcp_field
    cbz     x0, .Lh_badparams

    adrp    x9, _mcp_name@PAGE
    add     x9, x9, _mcp_name@PAGEOFF

    mov     x0, x9
    adrp    x1, L_u_commands@PAGE
    add     x1, x1, L_u_commands@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_res_commands

    mov     x0, x9
    adrp    x1, L_u_config@PAGE
    add     x1, x1, L_u_config@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_res_config

    mov     x0, x9
    adrp    x1, L_u_trouble@PAGE
    add     x1, x1, L_u_trouble@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_res_trouble

    mov     x0, x9
    adrp    x1, L_u_mcp@PAGE
    add     x1, x1, L_u_mcp@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Lh_res_mcp

    adrp    x0, L_msg_nores@PAGE
    add     x0, x0, L_msg_nores@PAGEOFF
    mov     w1, #RPC_PARAMS
    bl      _mcp_error
    b       .Lh_done

.Lh_res_commands:
    adrp    x10, L_u_commands@PAGE
    add     x10, x10, L_u_commands@PAGEOFF
    adrp    x11, _mcp_res_commands@PAGE
    add     x11, x11, _mcp_res_commands@PAGEOFF
    b       .Lh_res_render

.Lh_res_config:
    adrp    x10, L_u_config@PAGE
    add     x10, x10, L_u_config@PAGEOFF
    adrp    x11, _mcp_res_config@PAGE
    add     x11, x11, _mcp_res_config@PAGEOFF
    b       .Lh_res_render

.Lh_res_trouble:
    adrp    x10, L_u_trouble@PAGE
    add     x10, x10, L_u_trouble@PAGEOFF
    adrp    x11, _mcp_res_trouble@PAGE
    add     x11, x11, _mcp_res_trouble@PAGEOFF
    b       .Lh_res_render

.Lh_res_mcp:
    adrp    x10, L_u_mcp@PAGE
    add     x10, x10, L_u_mcp@PAGEOFF
    adrp    x11, _mcp_res_mcp@PAGE
    add     x11, x11, _mcp_res_mcp@PAGEOFF

.Lh_res_render:
    stp     x10, x11, [sp, #64]

    bl      _mcp_reply_open
    adrp    x0, L_res_head@PAGE
    add     x0, x0, L_res_head@PAGEOFF
    bl      _mcp_put
    ldr     x0, [sp, #64]                // uri
    bl      _mcp_put
    adrp    x0, L_res_mid@PAGE
    add     x0, x0, L_res_mid@PAGEOFF
    bl      _mcp_put
    ldr     x0, [sp, #72]                // body
    bl      _mcp_put_escaped
    adrp    x0, L_res_tail@PAGE
    add     x0, x0, L_res_tail@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close
    b       .Lh_done

.Lh_badparams:
    adrp    x0, L_msg_badparams@PAGE
    add     x0, x0, L_msg_badparams@PAGEOFF
    mov     w1, #RPC_PARAMS
    bl      _mcp_error
    b       .Lh_done

    // tools/call -- params.name picks the verb, params.arguments feeds it
.Lh_tools_call:
    mov     x0, x19
    bl      _mcp_params_ptr
    cbz     x0, .Lh_badparams
    mov     x22, x0                      // params

    mov     x2, x22
    adrp    x0, _mcp_name@PAGE
    add     x0, x0, _mcp_name@PAGEOFF
    mov     x1, #TOK_MAX
    adrp    x3, L_key_name@PAGE
    add     x3, x3, L_key_name@PAGEOFF
    bl      _mcp_field
    cbz     x0, .Lh_badparams

    mov     x0, x22
    adrp    x1, L_key_arguments@PAGE
    add     x1, x1, L_key_arguments@PAGEOFF
    bl      _mcp_value
    adrp    x9, _mcp_args@PAGE
    add     x9, x9, _mcp_args@PAGEOFF
    str     x0, [x9]                     // 0 when the call carries no arguments

    adrp    x21, _mcp_name@PAGE
    add     x21, x21, _mcp_name@PAGEOFF

    mov     x0, x21
    adrp    x1, L_t_version@PAGE
    add     x1, x1, L_t_version@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_version

    mov     x0, x21
    adrp    x1, L_t_help@PAGE
    add     x1, x1, L_t_help@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_help

    mov     x0, x21
    adrp    x1, L_t_status@PAGE
    add     x1, x1, L_t_status@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_status

    mov     x0, x21
    adrp    x1, L_t_ps@PAGE
    add     x1, x1, L_t_ps@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_ps

    mov     x0, x21
    adrp    x1, L_t_stat@PAGE
    add     x1, x1, L_t_stat@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_stat

    mov     x0, x21
    adrp    x1, L_t_doctor@PAGE
    add     x1, x1, L_t_doctor@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_doctor

    mov     x0, x21
    adrp    x1, L_t_selftest@PAGE
    add     x1, x1, L_t_selftest@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_selftest

    mov     x0, x21
    adrp    x1, L_t_bench@PAGE
    add     x1, x1, L_t_bench@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_bench

    mov     x0, x21
    adrp    x1, L_t_stop@PAGE
    add     x1, x1, L_t_stop@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_stop

    mov     x0, x21
    adrp    x1, L_t_start@PAGE
    add     x1, x1, L_t_start@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_start

    mov     x0, x21
    adrp    x1, L_t_logs@PAGE
    add     x1, x1, L_t_logs@PAGEOFF
    bl      _cb_streq
    cbnz    w0, .Ltool_logs

    adrp    x0, L_msg_notool@PAGE
    add     x0, x0, L_msg_notool@PAGEOFF
    mov     w1, #RPC_PARAMS
    bl      _mcp_error
    b       .Lh_done

.Ltool_version:
    adrp    x0, L_verb_version@PAGE
    add     x0, x0, L_verb_version@PAGEOFF
    b       .Ltool_simple
.Ltool_help:
    adrp    x0, L_verb_help@PAGE
    add     x0, x0, L_verb_help@PAGEOFF
    b       .Ltool_simple
.Ltool_status:
    adrp    x0, L_verb_status@PAGE
    add     x0, x0, L_verb_status@PAGEOFF
    b       .Ltool_simple
.Ltool_ps:
    adrp    x0, L_verb_ps@PAGE
    add     x0, x0, L_verb_ps@PAGEOFF
    b       .Ltool_simple
.Ltool_stat:
    adrp    x0, L_verb_stat@PAGE
    add     x0, x0, L_verb_stat@PAGEOFF
    b       .Ltool_simple
.Ltool_doctor:
    adrp    x0, L_verb_doctor@PAGE
    add     x0, x0, L_verb_doctor@PAGEOFF
    b       .Ltool_simple
.Ltool_selftest:
    adrp    x0, L_verb_selftest@PAGE
    add     x0, x0, L_verb_selftest@PAGEOFF
    b       .Ltool_simple
.Ltool_bench:
    adrp    x0, L_verb_bench@PAGE
    add     x0, x0, L_verb_bench@PAGEOFF
    b       .Ltool_simple
.Ltool_stop:
    adrp    x0, L_verb_stop@PAGE
    add     x0, x0, L_verb_stop@PAGEOFF


.Ltool_simple:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    sub     sp, sp, #96                  // argv[8], over-provisioned

    adrp    x9, _mcp_bin@PAGE
    add     x9, x9, _mcp_bin@PAGEOFF
    str     x9, [sp, #0]
    str     x0, [sp, #8]
    str     xzr, [sp, #16]

    mov     x0, sp
    bl      _mcp_exec
    bl      _mcp_tool_reply

    add     sp, sp, #96
    ldp     x29, x30, [sp], #64
    b       .Lh_done

    // start: optional --cpus / --memory pulled from the arguments object
.Ltool_start:
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    sub     sp, sp, #192                 // argv[10] at +0, digits at +96 and +128

    adrp    x9, _mcp_bin@PAGE
    add     x9, x9, _mcp_bin@PAGEOFF
    str     x9, [sp, #0]
    adrp    x9, L_verb_start@PAGE
    add     x9, x9, L_verb_start@PAGEOFF
    str     x9, [sp, #8]

    mov     x24, #2                      // next argv slot
    adrp    x9, _mcp_args@PAGE
    add     x9, x9, _mcp_args@PAGEOFF
    ldr     x20, [x9]
    cbz     x20, .Lstart_done

    mov     x0, x20
    adrp    x1, L_key_cpus@PAGE
    add     x1, x1, L_key_cpus@PAGEOFF
    bl      _mcp_value
    cbz     x0, .Lstart_mem
    bl      _cb_atou
    cbz     x0, .Lstart_mem

    adrp    x9, L_opt_cpus@PAGE
    add     x9, x9, L_opt_cpus@PAGEOFF
    str     x9, [sp, x24, lsl #3]
    add     x24, x24, #1
    add     x1, sp, #96
    bl      _cb_utoa
    add     x9, sp, #96
    str     x9, [sp, x24, lsl #3]
    add     x24, x24, #1

.Lstart_mem:
    mov     x0, x20
    adrp    x1, L_key_memory@PAGE
    add     x1, x1, L_key_memory@PAGEOFF
    bl      _mcp_value
    cbz     x0, .Lstart_done
    bl      _cb_atou
    cbz     x0, .Lstart_done

    adrp    x9, L_opt_memory@PAGE
    add     x9, x9, L_opt_memory@PAGEOFF
    str     x9, [sp, x24, lsl #3]
    add     x24, x24, #1
    add     x1, sp, #128
    bl      _cb_utoa
    add     x9, sp, #128
    str     x9, [sp, x24, lsl #3]
    add     x24, x24, #1

.Lstart_done:
    str     xzr, [sp, x24, lsl #3]

    mov     x0, sp
    bl      _mcp_exec
    bl      _mcp_tool_reply

    add     sp, sp, #192
    ldp     x29, x30, [sp], #80
    b       .Lh_done

    // logs: read the file here rather than through a child process, so the
    // tool still works when the daemon is not running to write more of it
.Ltool_logs:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    mov     x21, #DEFAULT_LOG_LINES

    adrp    x9, _mcp_args@PAGE
    add     x9, x9, _mcp_args@PAGEOFF
    ldr     x20, [x9]
    cbz     x20, 1f
    mov     x0, x20
    adrp    x1, L_key_lines@PAGE
    add     x1, x1, L_key_lines@PAGEOFF
    bl      _mcp_value
    cbz     x0, 1f
    bl      _cb_atou
    cbz     x0, 1f
    mov     x21, x0
1:  mov     x0, x21
    bl      _mcp_read_log
    bl      _mcp_tool_reply

    ldp     x29, x30, [sp], #48
    b       .Lh_done

.Lh_done:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #128
    ret

// ---------------------------------------------------------------------------
// replies

// void mcp_reply_open(void) -- {"jsonrpc":"2.0","id":<id>,"result":
.globl  _mcp_reply_open
.p2align 2
_mcp_reply_open:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp

    adrp    x0, L_reply_head@PAGE
    add     x0, x0, L_reply_head@PAGEOFF
    bl      _mcp_put

    adrp    x9, _mcp_idlen@PAGE
    add     x9, x9, _mcp_idlen@PAGEOFF
    ldr     x2, [x9]
    adrp    x0, _mcp_idtok@PAGE
    add     x0, x0, _mcp_idtok@PAGEOFF
    mov     x1, x2
    bl      _mcp_putn

    adrp    x0, L_reply_mid@PAGE
    add     x0, x0, L_reply_mid@PAGEOFF
    bl      _mcp_put

    ldp     x29, x30, [sp], #32
    ret

// void mcp_reply_close(void)
.globl  _mcp_reply_close
.p2align 2
_mcp_reply_close:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    adrp    x0, L_reply_end@PAGE
    add     x0, x0, L_reply_end@PAGEOFF
    bl      _mcp_put
    bl      _mcp_flush
    ldp     x29, x30, [sp], #32
    ret

// void mcp_error(const char *msg /x0/, int code /w1/)
// A protocol-level failure. Only sent when there was an id to echo; a
// notification that cannot be parsed is dropped, which is what the spec asks.
.globl  _mcp_error
.p2align 2
_mcp_error:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]

    mov     x19, x0
    mov     w20, w1

    adrp    x9, _mcp_idlen@PAGE
    add     x9, x9, _mcp_idlen@PAGEOFF
    ldr     x9, [x9]
    cbz     x9, .Le_done

    adrp    x0, L_err_head@PAGE
    add     x0, x0, L_err_head@PAGEOFF
    bl      _mcp_put

    adrp    x9, _mcp_idlen@PAGE
    add     x9, x9, _mcp_idlen@PAGEOFF
    ldr     x2, [x9]
    adrp    x0, _mcp_idtok@PAGE
    add     x0, x0, _mcp_idtok@PAGEOFF
    mov     x1, x2
    bl      _mcp_putn

    adrp    x0, L_err_mid@PAGE
    add     x0, x0, L_err_mid@PAGEOFF
    bl      _mcp_put

    mov     w0, w20
    bl      _mcp_put_num

    adrp    x0, L_err_msg@PAGE
    add     x0, x0, L_err_msg@PAGEOFF
    bl      _mcp_put

    mov     x0, x19
    bl      _mcp_put_escaped

    adrp    x0, L_err_tail@PAGE
    add     x0, x0, L_err_tail@PAGEOFF
    bl      _mcp_put
    bl      _mcp_flush

.Le_done:
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// void mcp_tool_reply(int status /w0/)
// Wraps the captured output in the content array. isError carries the child's
// exit status, so a model can tell "the command failed" from "the command said
// something surprising".
.globl  _mcp_tool_reply
.p2align 2
_mcp_tool_reply:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    str     x19, [sp, #16]

    mov     w19, w0

    bl      _mcp_reply_open
    adrp    x0, L_tool_head@PAGE
    add     x0, x0, L_tool_head@PAGEOFF
    bl      _mcp_put

    adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    ldr     x10, [x9]
    cbz     x10, 1f
    adrp    x0, _mcp_cap@PAGE
    add     x0, x0, _mcp_cap@PAGEOFF
    bl      _mcp_put_escaped
    b       2f
1:  cmp     w19, #0
    b.eq    3f
    adrp    x0, L_msg_nobin@PAGE
    add     x0, x0, L_msg_nobin@PAGEOFF
    bl      _mcp_put
    b       2f
3:  adrp    x0, L_tool_none@PAGE
    add     x0, x0, L_tool_none@PAGEOFF
    bl      _mcp_put
2:
    adrp    x0, L_tool_mid@PAGE
    add     x0, x0, L_tool_mid@PAGEOFF
    bl      _mcp_put

    cmp     w19, #0
    b.eq    4f
    adrp    x0, L_true@PAGE
    add     x0, x0, L_true@PAGEOFF
    b       5f
4:  adrp    x0, L_false@PAGE
    add     x0, x0, L_false@PAGEOFF
5:  bl      _mcp_put

    adrp    x0, L_close_obj@PAGE
    add     x0, x0, L_close_obj@PAGEOFF
    bl      _mcp_put
    bl      _mcp_reply_close

    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// ---------------------------------------------------------------------------
// running the CLI

// int mcp_exec(char **argv /x0/)
// Runs argv with stdout and stderr on one pipe, captures up to MCP_CAP_MAX
// bytes, and returns the exit status, or -1 if it could not be started at all.
// The pipe is drained even after the buffer is full: a child blocked on a full
// pipe never exits, and the wait below would hang forever.
.globl  _mcp_exec
.p2align 2
_mcp_exec:
    stp     x29, x30, [sp, #-160]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     x19, x0

    add     x0, sp, #128                 // int fds[2]
    bl      _pipe
    cbnz    w0, .Lex_fail

    bl      _fork
    cmp     w0, #0
    b.lt    .Lex_fail
    b.gt    .Lex_parent

    // child: both streams onto the write end, then exec
    ldr     w0, [sp, #128]
    bl      _close
    ldr     w0, [sp, #132]
    mov     w1, #1
    bl      _dup2
    ldr     w0, [sp, #132]
    mov     w1, #2
    bl      _dup2
    ldr     w0, [sp, #132]
    bl      _close

    ldr     x0, [x19]                    // file to execute
    mov     x1, x19                      // argv for it
    bl      _execvp

    mov     w0, #127                     // exec failed: nothing ran
    bl      _exit

.Lex_parent:
    mov     w20, w0                      // pid
    ldr     w0, [sp, #132]
    bl      _close

    adrp    x21, _mcp_cap@PAGE
    add     x21, x21, _mcp_cap@PAGEOFF
    mov     x22, #0                      // captured

.Lex_read:
    mov     x23, #MCP_CAP_MAX
    sub     x23, x23, #1
    sub     x23, x23, x22                // room
    cbz     x23, .Lex_drain

    ldr     w0, [sp, #128]
    add     x1, x21, x22
    mov     x2, x23
    bl      _read
    cmp     x0, #0
    b.le    .Lex_closed
    add     x22, x22, x0
    b       .Lex_read

.Lex_drain:
    ldr     w0, [sp, #128]
    add     x1, sp, #64                  // 64-byte scratch inside the frame
    mov     x2, #64
    bl      _read
    cmp     x0, #0
    b.gt    .Lex_drain

.Lex_closed:
    ldr     w0, [sp, #128]
    bl      _close

    add     x1, sp, #72                  // int status
    mov     w0, w20
    mov     x2, #0
    bl      _waitpid

    cbz     x22, 1f
    adrp    x9, _mcp_cap@PAGE
    add     x9, x9, _mcp_cap@PAGEOFF
    strb    wzr, [x9, x22]
1:  adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    str     x22, [x9]

    ldr     w9, [sp, #72]
    and     w10, w9, #0x7f
    cbz     w10, 2f
    mov     x0, #-1                      // killed by a signal
    b       3f
2:  lsr     w0, w9, #8
    and     w0, w0, #0xff
3:  b       .Lex_out

.Lex_fail:
    adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    str     xzr, [x9]
    mov     x0, #-1

.Lex_out:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #160
    ret

// size_t mcp_log_tail(char *buf /x0/, size_t n /x1/, uint64_t lines /x2/)
// Two jobs in one pass over the tail:
//   - keep only the last `lines` lines, because a log is not a document
//   - drop ANSI CSI sequences, because the daemon colours the file too and a
//     model reading escape codes learns nothing
// Returns the new length and NUL terminates.
.globl  _mcp_log_tail
.p2align 2
_mcp_log_tail:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #48]

    mov     x19, x0
    mov     x20, x1
    mov     x21, x2

    mov     x9, x20
    mov     x10, #0
    add     x11, x21, #1
.Lt_find:
    cbz     x9, .Lt_start
    sub     x9, x9, #1
    ldrb    w12, [x19, x9]
    cmp     w12, #10
    b.ne    .Lt_find
    add     x10, x10, #1
    cmp     x10, x11
    b.lo    .Lt_find

.Lt_start:
    sub     x20, x20, x9
    mov     x3, x19
    add     x3, x3, x9
    cbz     x9, .Lt_copy
    add     x3, x3, #1
    sub     x20, x20, #1

.Lt_copy:
    mov     x22, x19                     // destination cursor
    mov     x23, x20                     // bytes left to look at
.Lt_loop:
    cbz     x23, .Lt_done
    ldrb    w6, [x3], #1
    sub     x23, x23, #1
    cmp     w6, #27                      // ESC
    b.ne    .Lt_emit
    cbz     x23, .Lt_emit
    ldrb    w7, [x3]
    cmp     w7, #91                      // '['
    b.ne    .Lt_emit
    add     x3, x3, #1                   // skip the '[', not a final byte
    sub     x23, x23, #1
.Lt_csi:
    cbz     x23, .Lt_done
    ldrb    w7, [x3], #1
    sub     x23, x23, #1
    cmp     w7, #0x40
    b.lo    .Lt_csi
    cmp     w7, #0x7e
    b.hi    .Lt_csi
    b       .Lt_loop
.Lt_emit:
    strb    w6, [x22], #1
    b       .Lt_loop

.Lt_done:
    strb    wzr, [x22]
    sub     x0, x22, x19

    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldr     x23, [sp, #48]
    ldp     x29, x30, [sp], #64
    ret

// int mcp_read_log(uint64_t lines /x0/)
// Reads the tail of $HOME/.capybara/capybara.log into the capture buffer and
// trims it to the last `lines` lines. Returns 0, or -1 with a message in the
// buffer when the file cannot be read.
.globl  _mcp_read_log
.p2align 2
_mcp_read_log:
    stp     x29, x30, [sp, #-128]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    mov     x19, x0                      // lines wanted
    cbnz    x19, 1f
    mov     x19, #DEFAULT_LOG_LINES
1:
    adrp    x0, L_env_home@PAGE
    add     x0, x0, L_env_home@PAGEOFF
    bl      _getenv
    cbz     x0, .Llog_fail

    // path = $HOME + "/.capybara/capybara.log"
    mov     x20, x0
    adrp    x21, _mcp_tmp@PAGE
    add     x21, x21, _mcp_tmp@PAGEOFF
    mov     x0, x21
    mov     x1, x20
    mov     x2, #PATH_MAX
    bl      _cb_strlcpy
    mov     x0, x21
    bl      _cb_strlen
    add     x9, x21, x0
    mov     x0, x9
    adrp    x1, L_sfx_log@PAGE
    add     x1, x1, L_sfx_log@PAGEOFF
    mov     x2, #32
    bl      _cb_strlcpy

    mov     x0, x21
    mov     w1, #O_RDONLY
    mov     w2, #0
    bl      _cb_open
    cmp     w0, #0
    b.lt    .Llog_fail
    mov     w20, w0

    // from the end, so a 400 MiB log does not need a 400 MiB buffer
    mov     w0, w20
    mov     x1, #0
    mov     w2, #2                       // SEEK_END
    bl      _lseek
    cmp     x0, #0
    b.lt    .Llog_close_fail
    mov     x22, x0                      // size

    mov     x23, #LOG_TAIL_BYTES
    cmp     x22, x23
    b.lo    2f
    sub     x23, x22, x23
    b       3f
2:  mov     x23, #0
3:  mov     w0, w20
    mov     x1, x23
    mov     w2, #0                       // SEEK_SET
    bl      _lseek

    adrp    x21, _mcp_cap@PAGE
    add     x21, x21, _mcp_cap@PAGEOFF
    mov     w0, w20
    mov     x1, x21
    mov     x2, #MCP_CAP_MAX
    sub     x2, x2, #1
    bl      _read
    cmp     x0, #0
    b.le    .Llog_close_fail
    mov     x22, x0

    mov     w0, w20
    bl      _close

    strb    wzr, [x21, x22]

    mov     x0, x21
    mov     x1, x22
    mov     x2, x19
    bl      _mcp_log_tail                // trims to lines, strips ANSI
    mov     x23, x0

    adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    str     x23, [x9]
    mov     x0, #0
    b       .Llog_out

.Llog_close_fail:
    mov     w0, w20
    bl      _close
.Llog_fail:
    adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    str     xzr, [x9]
    adrp    x0, _mcp_cap@PAGE
    add     x0, x0, _mcp_cap@PAGEOFF
    adrp    x1, L_msg_nolog@PAGE
    add     x1, x1, L_msg_nolog@PAGEOFF
    mov     x2, #160
    bl      _cb_strlcpy
    adrp    x9, _mcp_caplen@PAGE
    add     x9, x9, _mcp_caplen@PAGEOFF
    mov     x10, #96
    str     x10, [x9]
    mov     x0, #-1

.Llog_out:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x23, x24, [sp, #48]
    ldp     x29, x30, [sp], #128
    ret

// ---------------------------------------------------------------------------
// small helpers

// char *mcp_params_ptr(const char *buf /x0/)
.globl  _mcp_params_ptr
.p2align 2
_mcp_params_ptr:
    adrp    x1, L_key_params@PAGE
    add     x1, x1, L_key_params@PAGEOFF
    b       _mcp_value

// void mcp_say(const char *s /x0/) -- stdout
.globl  _mcp_say
.p2align 2
_mcp_say:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]
    mov     x19, x0
    bl      _cb_strlen
    mov     x2, x0
    mov     x1, x19
    mov     w0, #1
    bl      _mcp_write_all
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

.globl  _mcp_say_err
.p2align 2
_mcp_say_err:
    stp     x29, x30, [sp, #-32]!
    mov     x29, sp
    str     x19, [sp, #16]
    mov     x19, x0
    bl      _cb_strlen
    mov     x2, x0
    mov     x1, x19
    mov     w0, #2
    bl      _mcp_write_all
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// size_t mcp_field_raw(char *dst /x0/, size_t cap /x1/, const char *buf /x2/,
//                      const char *key /x3/)
// Same as mcp_field but keeps the token verbatim, quotes and all. An id of
// "7" and an id of 7 are different values and have to come back that way.
.globl  _mcp_field_raw
.p2align 2
_mcp_field_raw:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0
    mov     x20, x1
    mov     x0, x2
    mov     x1, x3
    bl      _mcp_value
    cbz     x0, 1f
    mov     x21, x0
    mov     x0, x19
    mov     x1, x20
    mov     x2, x21
    bl      _mcp_raw_token
    b       2f
1:  mov     x0, #0
2:  ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

// size_t mcp_field(char *dst /x0/, size_t cap /x1/, const char *buf /x2/,
//                  const char *key /x3/)
// Finds key, then copies its value: a string is unquoted, anything else is kept
// verbatim, which is how an id of 0 stays a number. Returns the length, or 0
// when the key is absent.
.globl  _mcp_field
.p2align 2
_mcp_field:
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    mov     x19, x0
    mov     x20, x1
    mov     x0, x2
    mov     x1, x3
    bl      _mcp_value
    cbz     x0, .Lf_zero
    mov     x21, x0

    ldrb    w9, [x21]
    cmp     w9, #34                      // quoted string
    b.ne    1f
    mov     x0, x19
    mov     x1, x20
    mov     x2, x21
    bl      _mcp_copy_string
    b       .Lf_out
1:  mov     x0, x19
    mov     x1, x20
    mov     x2, x21
    bl      _mcp_raw_token
    b       .Lf_out

.Lf_zero:
    mov     x0, #0
.Lf_out:
    ldp     x19, x20, [sp, #16]
    ldp     x21, x22, [sp, #32]
    ldp     x29, x30, [sp], #64
    ret

.section __TEXT,__const
.p2align 3

L_self_default: .asciz "capybara-mcp"
L_env_bin:      .asciz "CAPYBARA_BIN"
L_env_home:     .asciz "HOME"
L_capybara_name:.asciz "capybara"
L_sfx_log:      .asciz "/.capybara/capybara.log"

L_flag_help:    .asciz "--help"
L_flag_version: .asciz "--version"
L_flag_config:  .asciz "--print-config"
L_v_prefix:     .asciz "capybara-mcp "
L_nl:           .asciz "\n"
L_err_flag:     .asciz "capybara-mcp: unknown option; try --help\n"

L_cfg_head:     .ascii "{\"mcpServers\":{\"capybara\":{\"command\":\""
.equ L_cfg_head_len, . - L_cfg_head
L_cfg_tail:     .ascii "\"}}}\n"
.equ L_cfg_tail_len, . - L_cfg_tail

// request keys and methods
L_key_id:       .asciz "\"id\""
L_key_method:   .asciz "\"method\""
L_key_params:   .asciz "\"params\""
L_key_name:     .asciz "\"name\""
L_key_uri:      .asciz "\"uri\""
L_key_arguments:.asciz "\"arguments\""
L_key_cpus:     .asciz "\"cpus\""
L_key_memory:   .asciz "\"memory\""
L_key_lines:    .asciz "\"lines\""
L_null:         .asciz "null"

L_m_notif:      .asciz "notifications/"
L_m_initialize: .asciz "initialize"
L_m_ping:       .asciz "ping"
L_m_tools_list: .asciz "tools/list"
L_m_tools_call: .asciz "tools/call"
L_m_prompts_list:.asciz "prompts/list"
L_m_prompts_get: .asciz "prompts/get"
L_m_res_list:   .asciz "resources/list"
L_m_res_read:   .asciz "resources/read"

// tool names
L_t_version:    .asciz "capybara_version"
L_t_help:       .asciz "capybara_help"
L_t_status:     .asciz "capybara_status"
L_t_ps:         .asciz "capybara_ps"
L_t_stat:       .asciz "capybara_stat"
L_t_doctor:     .asciz "capybara_doctor"
L_t_selftest:   .asciz "capybara_selftest"
L_t_bench:      .asciz "capybara_bench"
L_t_stop:       .asciz "capybara_stop"
L_t_start:      .asciz "capybara_start"
L_t_logs:       .asciz "capybara_logs"

// verbs
L_verb_version: .asciz "version"
L_verb_help:    .asciz "help"
L_verb_status:  .asciz "status"
L_verb_ps:      .asciz "ps"
L_verb_stat:    .asciz "stat"
L_verb_doctor:  .asciz "doctor"
L_verb_selftest:.asciz "selftest"
L_verb_bench:   .asciz "bench"
L_verb_stop:    .asciz "stop"
L_verb_start:   .asciz "start"

L_opt_cpus:     .asciz "--cpus"
L_opt_memory:   .asciz "--memory"

// prompt and resource names
L_n_setup:      .asciz "setup"
L_n_trouble:    .asciz "troubleshoot"
L_n_size:       .asciz "size-the-guest"
L_desc_setup:   .asciz "Install capybara and get the first container running on this Mac"
L_desc_trouble: .asciz "Work out why docker cannot reach the capybara socket"
L_desc_size:    .asciz "Pick --cpus and --memory for this machine"

L_u_commands:   .asciz "capybara://reference/commands"
L_u_config:     .asciz "capybara://reference/config"
L_u_trouble:    .asciz "capybara://reference/troubleshooting"
L_u_mcp:        .asciz "capybara://reference/mcp"

// response fragments
L_reply_head:   .asciz "{\"jsonrpc\":\"2.0\",\"id\":"
L_reply_mid:    .asciz ",\"result\":"
L_reply_end:    .asciz "}\n"
L_empty_obj:    .asciz "{}"
L_close_obj:    .asciz "}"
L_minus:        .asciz "-"

L_init_body:    .asciz "{\"protocolVersion\":\"2024-11-05\",\"capabilities\":{\"tools\":{},\"prompts\":{},\"resources\":{}},\"serverInfo\":{\"name\":\"capybara\",\"version\":\""
L_init_tail:    .asciz "\"},\"instructions\":\"capybara runs Docker containers in a lightweight arm64 VM. Call capybara_doctor first when anything looks broken: it checks every link in the chain. Guest memory is in MiB, and sizes only take effect at start time.\"}"

L_tool_head:    .asciz "{\"content\":[{\"type\":\"text\",\"text\":\""
L_tool_mid:     .asciz "\"}],\"isError\":"
L_tool_none:    .asciz "(no output)"
L_true:         .asciz "true"
L_false:        .asciz "false"

L_prompt_head:  .asciz "{\"description\":\""
L_prompt_mid:   .asciz "\",\"messages\":[{\"role\":\"user\",\"content\":{\"type\":\"text\",\"text\":\""
L_prompt_tail:  .asciz "\"}}]}"

L_res_head:     .asciz "{\"contents\":[{\"uri\":\""
L_res_mid:      .asciz "\",\"mimeType\":\"text/markdown\",\"text\":\""
L_res_tail:     .asciz "\"}]}"

L_err_head:     .asciz "{\"jsonrpc\":\"2.0\",\"id\":"
L_err_mid:      .asciz ",\"error\":{\"code\":-"
L_err_msg:      .asciz ",\"message\":\""
L_err_tail:     .asciz "\"}}\n"

L_msg_nomethod: .asciz "method not found"
L_msg_badreq:   .asciz "invalid request: no method"
L_msg_badparams:.asciz "missing params"
L_msg_notool:   .asciz "unknown tool"
L_msg_noprompt: .asciz "unknown prompt"
L_msg_nores:    .asciz "unknown resource"
L_msg_nobin:    .asciz "could not run capybara: check that it is installed and on PATH, or set CAPYBARA_BIN"
L_msg_nolog:    .asciz "no log yet: start capybara once so it writes ~/.capybara/capybara.log"

.section __DATA,__bss
.p2align 4
_mcp_in:        .space MCP_LINE_MAX
_mcp_cap:       .space MCP_CAP_MAX
_mcp_caplen:    .space 8
_mcp_bin:       .space PATH_MAX
_mcp_self:      .space PATH_MAX
_mcp_idtok:     .space TOK_MAX
_mcp_idlen:     .space 8
_mcp_method:    .space TOK_MAX
_mcp_name:      .space TOK_MAX
_mcp_args:      .space 8
_mcp_tmp:       .space PATH_MAX
