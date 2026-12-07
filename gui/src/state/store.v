module state

import ipc
import time

// Everything the window renders, in one place. A poll replaces the page; the
// selection survives it, so the inspector does not jump while stats move.
pub struct Store {
pub mut:
	page       ipc.StatsPage
	selected   int
	connected  bool
	last_poll  time.Time
	last_error string
}

pub fn (mut s Store) apply(page ipc.StatsPage) {
	s.page = page
	s.connected = true
	s.last_error = ''
	s.last_poll = time.now()
	if s.selected >= s.page.count {
		s.selected = if s.page.count > 0 { s.page.count - 1 } else { 0 }
	}
}

pub fn (mut s Store) mark_down(err string) {
	s.connected = false
	s.last_error = err
}

pub fn (mut s Store) mark_up() {
	s.connected = true
	s.last_error = ''
}

pub fn (s &Store) count() int {
	return s.page.count
}

pub fn (s &Store) at(i int) ?ipc.ContainerInfo {
	if i < 0 || i >= s.page.count {
		return none
	}
	return s.page.items[i]
}

pub fn (s &Store) selected_info() ?ipc.ContainerInfo {
	return s.at(s.selected)
}

pub fn (mut s Store) select(i int) {
	if i < 0 || i >= s.page.count {
		return
	}
	s.selected = i
}

pub fn (mut s Store) step(delta int) {
	if s.page.count == 0 {
		s.selected = 0
		return
	}
	mut next := s.selected + delta
	if next < 0 {
		next = 0
	}
	if next >= s.page.count {
		next = s.page.count - 1
	}
	s.selected = next
}

pub fn (s &Store) running() int {
	mut n := 0
	for i in 0 .. s.page.count {
		if s.page.items[i].is_running() {
			n++
		}
	}
	return n
}

pub fn (s &Store) cpu_percent() f32 {
	mut total := f32(0)
	for i in 0 .. s.page.count {
		total += s.page.items[i].cpu_percent()
	}
	return total
}

pub fn (s &Store) engine_cpu_percent() f32 {
	return f32(s.page.cpu_permil) / f32(10)
}

pub fn (s &Store) engine_mem_mib() f32 {
	return f32(s.page.mem_kib) / f32(1024)
}

pub fn (s &Store) engine_uptime_label() string {
	sec := s.page.uptime_sec
	if sec < 60 {
		return '${sec}s'
	}
	if sec < 3600 {
		return '${sec / 60}m'
	}
	return '${sec / 3600}h${(sec % 3600) / 60:02}m'
}

pub fn (s &Store) engine_label() string {
	return match s.page.engine {
		.up { 'running' }
		.starting { 'starting' }
		.down { 'stopped' }
	}
}
