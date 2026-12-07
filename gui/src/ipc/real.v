module ipc

import capy
import docker
import time

// Reads the live daemon instead of a synthetic page: the control socket answers
// the engine side, and the Docker Engine API over capybara's docker.sock answers
// the container side. Nothing here invents data.
pub struct RealBackend {
mut:
	control    string
	docker     string
	sampled_at time.Time
	ids        []string
	samples    []docker.Sample
	cache_n    int
}

pub fn new_real(control_socket string, docker_socket string) RealBackend {
	return RealBackend{
		control: control_socket
		docker:  docker_socket
		ids:     []string{len: max_containers}
		samples: []docker.Sample{len: max_containers}
	}
}

pub fn (mut b RealBackend) connect() ! {
	capy.stat(b.control)!
}

pub fn (mut b RealBackend) close() {}

pub fn (mut b RealBackend) stats() !StatsPage {
	fields := capy.stat(b.control)!
	mut page := StatsPage{}
	page.engine = engine_from_word(fields['state'] or { '' })
	page.uptime_sec = u64((fields['uptime_s'] or { '0' }).int())
	page.mem_kib = u64((fields['rss_kb'] or { '0' }).int())
	page.active = (fields['active'] or { '0' }).int()

	list := docker.containers(b.docker) or { return page }
	b.refresh_samples(list)
	for c in list {
		if page.count >= max_containers {
			break
		}
		page.items[page.count] = b.info_for(c)
		page.count++
	}
	return page
}

fn (mut b RealBackend) refresh_samples(list []docker.Container) {
	if time.now() - b.sampled_at < 3 * time.second {
		return
	}
	b.sampled_at = time.now()
	b.cache_n = 0
	mut asked := 0
	for c in list {
		if c.state != 'running' || asked >= 8 {
			continue
		}
		asked++
		s := docker.sample(b.docker, c.id) or { continue }
		b.ids[b.cache_n] = c.id
		b.samples[b.cache_n] = s
		b.cache_n++
	}
}

fn (mut b RealBackend) cached(id string) ?docker.Sample {
	for i in 0 .. b.cache_n {
		if b.ids[i] == id {
			return b.samples[i]
		}
	}
	return none
}

fn (mut b RealBackend) info_for(c docker.Container) ContainerInfo {
	mut info := ContainerInfo{}
	put_fixed(&info.id[0], info.id.len, c.id)
	name := if c.names.len > 0 { c.names[0].trim_left('/') } else { c.id }
	put_fixed(&info.name[0], info.name.len, name)
	put_fixed(&info.image[0], info.image.len, c.image)
	info.state = docker_state(c.state)
	if c.state == 'running' && c.created > 0 {
		secs := time.now().unix() - c.created
		if secs > 0 {
			info.uptime_sec = u64(secs)
		}
	}
	for p in c.ports {
		if p.public_port > 0 {
			info.host_port = u16(p.public_port)
			info.guest_port = u16(p.private_port)
			break
		}
	}
	if s := b.cached(c.id) {
		info.cpu_permil = s.cpu_permil
		info.mem_kib = s.mem_kib
		info.net_rx_kb = s.rx_kb
		info.net_tx_kb = s.tx_kb
	}
	return info
}

pub fn (mut b RealBackend) images() ![]ImageInfo {
	list := docker.images(b.docker)!
	mut out := []ImageInfo{cap: list.len}
	for img in list {
		out << ImageInfo{
			id:      img.id
			tags:    img.tags
			size:    img.size
			created: img.created
		}
	}
	return out
}

pub fn (mut b RealBackend) remove_container(name string) ! {
	docker.remove_container(b.docker, name)!
}

pub fn (mut b RealBackend) remove_image(id string) ! {
	docker.remove_image(b.docker, id)!
}

pub fn (mut b RealBackend) command(op OpCode, name string) ! {
	action := match op {
		.start_app { 'start' }
		.stop_app { 'stop' }
		.kill_app { 'kill' }
		else { return error('${op} is not a container command') }
	}
	docker.containers_state(b.docker, name, action)!
}

// put_fixed copies into a fixed wire field, zeroing the tail. Like put_z in
// mock.v it takes a pointer: a `mut` slice of a fixed array is a copy in
// V 0.5.2, so writes through the slice would be lost.
fn put_fixed(dst &u8, size int, s string) {
	n := if s.len < size { s.len } else { size }
	for i in 0 .. size {
		unsafe { dst[i] = if i < n { s[i] } else { u8(0) } }
	}
}

fn docker_state(s string) u8 {
	return match s {
		'running' { u8(AppState.running) }
		'paused' { u8(AppState.paused) }
		else { u8(AppState.stopped) }
	}
}

fn engine_from_word(s string) EngineState {
	return match s {
		'running' { EngineState.up }
		'starting' { EngineState.starting }
		else { EngineState.down }
	}
}
