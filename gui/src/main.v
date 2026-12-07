import ipc
import state
import time
import ui

fn main() {
	cfg := parse_args() or {
		eprintln('capybara-gui: ${err.msg()}')
		exit(2)
	}
	if cfg.headless {
		mut backend := report_backend(cfg)
		run_report(cfg, mut backend)
		return
	}
	mut backend, mock_used := gui_backend(cfg)
	ui.run(mut backend, cfg.control_path, cfg.poll_ms, mock_used, cfg.theme, cfg.lang, app_version)
}

// The window opens even when the daemon is not there: it falls back to the
// generator and badges it, which beats a window that refuses to appear.
fn gui_backend(cfg Config) (ipc.Backend, bool) {
	$if mock ? {
		return ipc.new_mock(), true
	} $else {
		if cfg.mock {
			return ipc.new_mock(), true
		}
		mut client := ipc.new_real(cfg.control_path, cfg.docker_path)
		client.connect() or { return ipc.new_mock(), true }
		return client, false
	}
}

fn report_backend(cfg Config) ipc.Backend {
	$if mock ? {
		return ipc.new_mock()
	} $else {
		if cfg.mock {
			return ipc.new_mock()
		}
		return ipc.new_real(cfg.control_path, cfg.docker_path)
	}
}

fn run_report(cfg Config, mut backend ipc.Backend) {
	backend.connect() or {
		eprintln('capybara-gui: cannot reach ${cfg.control_path}: ${err.msg()}')
		eprintln('capybara-gui: is the daemon running? try `capybara start` or --mock')
		if !cfg.mock {
			exit(1)
		}
	}
	mut store := state.Store{}
	for {
		page := backend.stats() or {
			store.mark_down(err.msg())
			render(store, cfg)
			if cfg.once {
				backend.close()
				return
			}
			time.sleep(time.millisecond * cfg.poll_ms)
			continue
		}
		store.apply(page)
		render(store, cfg)
		if cfg.once {
			backend.close()
			return
		}
		time.sleep(time.millisecond * cfg.poll_ms)
	}
}

fn render(store &state.Store, cfg Config) {
	mut out := []string{}
	out << 'capybara · containers   ${store.running()} running of ${store.count()}'
	if store.connected {
		out << 'engine   : ${store.engine_label()}  cpu ${store.engine_cpu_percent():.1f}%  mem ${store.engine_mem_mib():.0f} MiB  up ${store.engine_uptime_label()}'
	} else {
		out << 'engine   : unreachable  ${store.last_error}'
	}
	out << 'wire     : ${ipc.header_size} B header + ${ipc.info_size} B per container'
	if cfg.once {
		out << 'control  : ${cfg.control_path}'
		out << 'docker   : ${cfg.docker_path}'
	}
	out << ''
	out << '${pad('name', 14)}${pad('image', 20)}${pad('state', 10)}${pad('cpu', 8)}${pad('mem', 9)}${pad('ports', 12)}id'
	for i in 0 .. store.count() {
		c := store.at(i) or { continue }
		out << '${pad(c.name_str(), 14)}${pad(c.image_str(), 20)}${pad(c.state_label(), 10)}${pad('${c.cpu_percent():.1f}%', 8)}${pad('${c.mem_mib():.0f} MiB', 9)}${pad(c.port_label(), 12)}${c.short_id()}'
	}
	println(out.join('\n'))
}

fn pad(s string, width int) string {
	if s.len >= width {
		return s
	}
	return s + ' '.repeat(width - s.len)
}
