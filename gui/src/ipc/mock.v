module ipc

import time

// Stands in for the daemon while the window is being built: same Backend
// methods, same page layout, values that move on their own.
pub struct MockClient {
mut:
	tick    u32
	items   [max_containers]ContainerInfo
	count   int
	images  []ImageInfo
	started time.Time
}

pub fn new_mock() MockClient {
	mut m := MockClient{
		started: time.now()
	}
	m.add('api-srv', 'alpine:3.20', u8(AppState.running), 8080, 80)
	m.add('pg', 'postgres:16-alpine', u8(AppState.running), 5432, 5432)
	m.add('worker', 'alpine:3.20', u8(AppState.stopped), 0, 0)
	m.images = [
		ImageInfo{
			id:      'sha256:3d1eef645a066aca02ab4e3171634688593c1b1f4c0240d55f644d2e5ed41d9c'
			tags:    ['alpine:3.20']
			size:    7_800_000
			created: time.now().unix() - 2 * 86400
		},
		ImageInfo{
			id:      'sha256:3613891b86329addb11b05b5425b69995b9c86abc479097fdf616b32f82011ed'
			tags:    ['postgres:16-alpine']
			size:    245_000_000
			created: time.now().unix() - 5 * 86400
		},
		ImageInfo{
			id:      'sha256:b5f69b218fe9cbac74ed4e1b92efe97318f767eba198abf4ae27ab4a5632ae02'
			tags:    ['busybox:latest']
			size:    1_200_000
			created: time.now().unix() - 9 * 86400
		},
	]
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
	put_z(&c.name[0], c.name.len, name)
	put_z(&c.image[0], c.image.len, image)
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

// put_z copies into a fixed wire field and keeps the tail zeroed. The field is
// passed as a pointer rather than `mut c.name[..]`: slicing a fixed array is a
// copy in V 0.5.2, so the bytes written through the slice would not land in the
// struct.
fn put_z(dst &u8, size int, s string) {
	n := if s.len < size { s.len } else { size - 1 }
	for i in 0 .. size {
		unsafe { dst[i] = if i < n { s[i] } else { u8(0) } }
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

pub fn (mut m MockClient) images() ![]ImageInfo {
	return m.images.clone()
}

pub fn (mut m MockClient) remove_container(name string) ! {
	for i in 0 .. m.count {
		if m.items[i].name_str() != name {
			continue
		}
		for j in i .. m.count - 1 {
			m.items[j] = m.items[j + 1]
		}
		m.count--
		return
	}
	return error('mock: no container named ${name}')
}

pub fn (mut m MockClient) remove_image(id string) ! {
	for i in 0 .. m.images.len {
		if m.images[i].id != id {
			continue
		}
		m.images.delete(i)
		return
	}
	return error('mock: no image ${id}')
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
