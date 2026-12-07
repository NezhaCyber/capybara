// The daemon writes these structs into the socket itself, so field order,
// widths and packing are the wire format. Every multi-byte field is little
// endian, which is also the AArch64 native order: the assembly side can hand
// the bytes over without converting anything.
module ipc

pub enum OpCode as u8 {
	get_stats   = 0x01
	start_app   = 0x02
	stop_app    = 0x03
	kill_app    = 0x04
	stream_logs = 0x05
}

pub enum AppState as u8 {
	stopped = 0
	running = 1
	paused  = 2
}

pub enum EngineState as u8 {
	down     = 0
	up       = 1
	starting = 2
}

pub const wire_magic = u32(0x43415042) // "CAPB", stored little endian
pub const wire_version = u16(1)
pub const max_containers = 32
pub const reply_ok = u8(0)

@[packed]
pub struct ContainerInfo {
pub mut:
	id         [16]u8
	name       [32]u8
	image      [48]u8
	state      u8
	cpu_permil u16
	mem_kib    u64
	net_rx_kb  u64
	net_tx_kb  u64
	uptime_sec u64
	host_port  u16
	guest_port u16
}

// get_stats answers with this header followed by `count` ContainerInfo values.
// The engine fields are here rather than in a second round trip: the footer of
// the window needs them on every poll.
@[packed]
pub struct StatsHeader {
pub:
	magic      u32
	version    u16
	count      u16
	engine     u8
	pad        [3]u8
	cpu_permil u16
	pad2       [2]u8
	mem_kib    u64
	uptime_sec u64
}

@[packed]
pub struct Command {
pub mut:
	op   u8
	pad  [3]u8
	name [32]u8
}

@[packed]
pub struct Reply {
pub:
	code u8
	pad  [7]u8
}

pub const info_size = int(sizeof(ContainerInfo))
pub const header_size = int(sizeof(StatsHeader))
pub const command_size = int(sizeof(Command))
pub const reply_size = int(sizeof(Reply))

// The UI side of the wire: a fixed page, so a poll never allocates.
pub struct StatsPage {
pub mut:
	count      int
	engine     EngineState
	active     int
	cpu_permil u16
	mem_kib    u64
	uptime_sec u64
	items      [max_containers]ContainerInfo
}

// ImageInfo is the UI-side shape of one row from the Docker image list.
pub struct ImageInfo {
pub mut:
	id      string
	tags    []string
	size    i64
	created i64
}

// Both transports implement this: the socket client and the mock generator.
pub interface Backend {
mut:
	connect() !
	close()
	stats() !StatsPage
	images() ![]ImageInfo
	command(op OpCode, name string) !
	remove_container(name string) !
	remove_image(id string) !
}

fn cstr(buf []u8) string {
	mut n := 0
	for n < buf.len && buf[n] != 0 {
		n++
	}
	return buf[..n].bytestr()
}

fn hex_byte(b u8) string {
	digits := '0123456789abcdef'
	return digits[b >> 4].ascii_str() + digits[b & 0x0f].ascii_str()
}

pub fn (c &ContainerInfo) name_str() string {
	return cstr(c.name[..])
}

pub fn (c &ContainerInfo) image_str() string {
	return cstr(c.image[..])
}

pub fn (c &ContainerInfo) state_enum() AppState {
	return match c.state {
		1 { AppState.running }
		2 { AppState.paused }
		else { AppState.stopped }
	}
}

pub fn (c &ContainerInfo) state_label() string {
	return match c.state_enum() {
		.running { 'running' }
		.paused { 'paused' }
		.stopped { 'stopped' }
	}
}

pub fn (c &ContainerInfo) is_running() bool {
	return c.state_enum() == .running
}

pub fn (c &ContainerInfo) cpu_percent() f32 {
	return f32(c.cpu_permil) / f32(10)
}

pub fn (c &ContainerInfo) mem_mib() f32 {
	return f32(c.mem_kib) / f32(1024)
}

pub fn (c &ContainerInfo) port_label() string {
	if c.host_port == 0 {
		return '-'
	}
	return '${c.host_port}:${c.guest_port}'
}

pub fn (c &ContainerInfo) uptime_label() string {
	if c.uptime_sec < 60 {
		return '${c.uptime_sec}s'
	}
	if c.uptime_sec < 3600 {
		return '${c.uptime_sec / 60}m'
	}
	return '${c.uptime_sec / 3600}h${(c.uptime_sec % 3600) / 60:02}m'
}

pub fn (c &ContainerInfo) short_id() string {
	mut out := ''
	for i in 0 .. 6 {
		out += hex_byte(c.id[i])
	}
	return out
}

pub fn make_command(op OpCode, name string) Command {
	mut cmd := Command{
		op: u8(op)
	}
	n := if name.len < cmd.name.len { name.len } else { cmd.name.len - 1 }
	for i in 0 .. n {
		cmd.name[i] = name[i]
	}
	return cmd
}

fn le_u16(b []u8, off int) u16 {
	return u16(b[off]) | (u16(b[off + 1]) << 8)
}

fn le_u32(b []u8, off int) u32 {
	return u32(b[off]) | (u32(b[off + 1]) << 8) | (u32(b[off + 2]) << 16) | (u32(b[off + 3]) << 24)
}

fn le_u64(b []u8, off int) u64 {
	mut v := u64(0)
	for i in 0 .. 8 {
		v |= u64(b[off + i]) << (8 * i)
	}
	return v
}

fn engine_from_byte(b u8) EngineState {
	return match b {
		1 { EngineState.up }
		2 { EngineState.starting }
		else { EngineState.down }
	}
}
