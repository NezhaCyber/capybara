// i18n.inc -- message ids shared by the CLI and the string tables.
//
// Anything a person reads goes through capy_msg(id). Keys in STATUS and STAT do
// not: they are the machine-readable surface and stay English.

.equ MSG_HELP,          0
.equ MSG_DOWN,          1
.equ MSG_UP,            2
.equ MSG_SLOW,          3
.equ MSG_STARTED,       4
.equ MSG_STOPPED,       5
.equ MSG_NOKERNEL,      6
.equ MSG_KERNEL_HINT,   7
.equ MSG_UNKNOWN,      8
.equ MSG_NO_INITRD,     9
.equ MSG_NEXT,         10
.equ MSG_GUEST_FAILED, 11
.equ MSG_DOCTOR_HEAD,  12
.equ MSG_CONTEXT,      13
.equ MSG_NO_ENGINE,    14
.equ MSG_CONTEXT_BACK, 15
.equ MSG_LEFT_DEFAULT, 16
.equ MSG_WAITING,      17
.equ MSG_BOOTING,      18
.equ MSG_STARTING_ENGINE, 19
.equ MSG_COUNT,         20

.equ LANG_EN,           0
.equ LANG_ZH,           1
