// mcp.inc -- sizes the MCP server works in.
//
// The server is a separate binary from capybara itself: it does not link
// Virtualization.framework, it does not touch the VM, and it is safe to leave
// running while the daemon does its own thing. The only shared code is
// src/sys/mem.s, because a JSON string is the same bytes either way.
//
// All three buffers exist once, in .bss, and are reset per message. A line
// longer than MCP_LINE_MAX is rejected rather than copied into a smaller
// buffer; no real client sends one, and truncating JSON silently is worse than
// saying so.

.equ MCP_LINE_MAX,   65536              // one newline-delimited JSON-RPC message
.equ MCP_OUT_MAX,   131072             // one response, tool output escaped inside it
.equ MCP_CAP_MAX,    32768             // captured stdout+stderr of one command
.equ MCP_NUM_MAX,       21             // decimal digits of a uint64 plus NUL

// access(2), for the search below. sys.inc carries F_OK and R_OK; this is the
// one the lookup needs.
.equ X_OK, 1

// Payload indices for the string table. Generated, so the numbers and the
// table order in text.s cannot drift apart.
.include "mcp/mcp_text.inc"

// JSON-RPC error codes, from the spec. Kept positive: the response prints the
// minus sign itself, because a negative immediate costs an extra instruction
// to materialise and reads worse at the call site.
.equ RPC_PARSE,      32700
.equ RPC_INVALID,    32600
.equ RPC_METHOD,     32601
.equ RPC_PARAMS,     32602
