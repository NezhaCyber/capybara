module ipc

import time

// Stands in for the daemon while the window is being built: same Backend
// methods, same page layout, values that move on their own.
pub struct MockClient {
mut:
	tick    u32
	items   [max_containers]ContainerInfo
	count   int
	started time.Time
}

pub fn new_mock() MockClient {
	mut m := MockClient{
		started: time.now()
	}
	m.add('api-srv', 'alpine:3.20', u8(AppState.running), 8080, 80)
	m.add('pg', 'postgres:16-alpine', u8(AppState.running), 5432, 5432)
	m.add('worker', 'alpine:3.20', u8(AppState.stopped), 0, 0)
	m.tick = 1
	return m
}

fn (mut m MockClient) add(name string, image string, state u8, host_port u16, guest_port u16) {
	if m.count >= max_containers {
		return
	}
	mut c := ContainerInfo{}
	for i in 0 .. 16 {
		c.id[i] = u8(0x40 + (m.count * 7 + i) % 26)
	}
	put_z(mut c.name[..], name)
	put_z(mut c.image[..], image)
	c.state = state
	c.cpu_permil = u16(20 + m.count * 37)
	c.mem_kib = u64(8_192 + m.count * 4_096)
	c.net_rx_kb = u64(m.count * 12)
	c.net_tx_kb = u64(m.count * 5)
	c.uptime_sec = u64(90 + m.count * 60)
	c.host_port = host_port
	c.guest_port = guest_port
	m.items[m.count] = c
	m.count++
}

// put_z copies into a fixed wire field and keeps the tail zeroed.
fn put_z(mut dst []u8, s string) {
	n := if s.len < dst.len { s.len } else { dst.len - 1 }
	for i in 0 .. dst.len {
		dst[i] = if i < n { s[i] } else { u8(0) }
	}
}

pub fn (mut m MockClient) connect() ! {}

pub fn (mut m MockClient) close() {}

pub fn (mut m MockClient) stats() !StatsPage {
	m.tick++
	mut page := StatsPage{}
	page.count = m.count
	page.engine = .up
	page.cpu_permil = u16(120 + (m.tick * 17) % 90)
	page.mem_kib = u64(6_144 + (m.tick * 13) % 512)
	page.uptime_sec = u64(m.tick)
	for i in 0 .. m.count {
		mut c := m.items[i]
		if c.state_enum() == .running {
			c.cpu_permil = u16(20 + (m.tick * 37 + u32(i) * 91) % 480)
			c.mem_kib = u64(12_000 + i * 2_048) + u64(m.tick % 1_024)
			c.net_rx_kb += 3
			c.net_tx_kb += 1
			c.uptime_sec += 1
		} else {
			c.cpu_permil = 0
		}
		m.items[i] = c
		page.items[i] = c
	}
	return page
}

pub fn (mut m MockClient) command(op OpCode, name string) ! {
	for i in 0 .. m.count {
		if m.items[i].name_str() != name {
			continue
		}
		mut c := m.items[i]
		match op {
			.start_app { c.state = u8(AppState.running) }
			.stop_app { c.state = u8(AppState.stopped) }
			.kill_app { c.state = u8(AppState.stopped) }
			else { return error('mock: ${op} is not a container command') }
		}

		m.items[i] = c
		return
	}
	return error('mock: no container named ${name}')
}
