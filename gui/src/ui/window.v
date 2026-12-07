module ui

import gg
import ipc
import state
import time

// Window geometry. The views take these as facts instead of measuring each
// other, so a resize stays a subtraction.
pub const win_w = 1180
pub const win_h = 760
pub const header_h = 64
pub const footer_h = 34
pub const sidebar_w = 216
pub const toolbar_h = 54
pub const table_head_h = 34
pub const row_h = 44
pub const inspector_h = 246

pub struct Rect {
pub:
	x int
	y int
	w int
	h int
}

pub struct App {
pub mut:
	ctx       &gg.Context = unsafe { nil }
	backend   ipc.Backend
	store     state.Store
	nav       int
	tab       int
	scroll    int
	hover     int
	poll_ms   int
	last_poll time.Time
	socket    string
	mock      bool
	toast     string
	toast_at  time.Time
}

pub fn run(mut backend ipc.Backend, socket string, poll_ms int, mock bool, fallback bool) {
	mut app := &App{
		backend:   backend
		poll_ms:   poll_ms
		socket:    socket
		mock:      mock
		last_poll: time.now()
	}
	app.ctx = gg.new_context(
		width:        win_w
		height:       win_h
		window_title: 'capybara'
		bg_color:     c_bg
		frame_fn:     frame_cb
		event_fn:     event_cb
		user_data:    voidptr(app)
		min_width:    900
		min_height:   560
	)
	backend.connect() or { app.note('cannot reach ${socket}: ${err.msg()}') }
	if fallback {
		app.note('no daemon at ${socket}, showing generated data')
	}
	app.ctx.run()
}

fn frame_cb(data voidptr) {
	mut app := unsafe { &App(data) }
	app.poll()
	app.draw()
}

fn event_cb(e &gg.Event, data voidptr) {
	mut app := unsafe { &App(data) }
	app.handle(e)
}

pub fn (mut app App) note(msg string) {
	app.toast = msg
	app.toast_at = time.now()
}

fn (app &App) width() int {
	return if app.ctx.width > 0 { app.ctx.width } else { win_w }
}

fn (app &App) height() int {
	return if app.ctx.height > 0 { app.ctx.height } else { win_h }
}

fn (mut app App) poll() {
	if time.now() - app.last_poll < time.millisecond * app.poll_ms {
		return
	}
	app.last_poll = time.now()
	page := app.backend.stats() or {
		app.store.mark_down(err.msg())
		return
	}
	app.store.apply(page)
}

fn (mut app App) draw() {
	w := app.width()
	h := app.height()
	app.ctx.begin()
	app.draw_header(w)
	app.draw_sidebar(h)
	app.draw_containers(w, h)
	app.draw_inspector(w, h)
	app.draw_footer(w, h)
	if app.toast != '' && time.now() - app.toast_at < 3 * time.second {
		app.draw_toast(w, h)
	}
	app.ctx.end()
}

fn (mut app App) draw_header(w int) {
	app.fill(0, 0, w, header_h, c_panel)
	app.hline(0, header_h - 1, w, c_line)
	app.strong(pad + 8, 18, 'capybara', fs_title, c_text)
	app.label(pad + 8, 42, 'container runtime · arm64', fs_small, c_faint)

	engine := app.store.engine_label()
	engine_color := if app.store.connected && app.store.page.engine == .up {
		c_green
	} else if app.store.connected {
		c_amber
	} else {
		c_red
	}
	pill_w := 176
	pill_x := w - pad - 8 - pill_w
	app.box(pill_x, 16, pill_w, 32, 16, c_raised)
	app.dot(pill_x + 16, 32, engine_color)
	app.label(pill_x + 28, 24, 'engine ${engine}', fs_small, c_text)
	app.right_label(w - pad - 8, 24, '${app.store.running()} running of ${app.store.count()}',
		fs_small, c_faint)

	if app.mock {
		badge_w := 52
		bx := pill_x - 12 - badge_w
		app.box(bx, 16, badge_w, 32, 16, gg.rgb(36, 42, 54))
		app.label(bx + 12, 24, 'mock', fs_small, c_amber)
	}
}

fn (mut app App) draw_footer(w int, h int) {
	app.fill(0, h - footer_h, w, footer_h, c_panel)
	app.hline(0, h - footer_h, w, c_line)
	engine_color := if app.store.connected && app.store.page.engine == .up {
		c_green
	} else if app.store.connected {
		c_amber
	} else {
		c_red
	}
	app.dot(pad + 8, h - footer_h / 2 - 1, engine_color)
	text := if app.store.connected {
		'engine ${app.store.engine_label()} · cpu ${app.store.engine_cpu_percent():.1f}% · mem ${app.store.engine_mem_mib():.0f} MiB · up ${app.store.engine_uptime_label()}'
	} else {
		'engine unreachable · ${app.store.last_error}'
	}
	app.label(pad + 18, h - footer_h / 2 - 8, text, fs_small, c_dim)
	app.right_label(w - pad - 8, h - footer_h / 2 - 8, 'socket ${app.socket} · poll ${app.poll_ms} ms',
		fs_small, c_faint)
}

fn (mut app App) draw_toast(w int, h int) {
	tw := app.ctx.text_width(app.toast) + 32
	x := (w - tw) / 2
	y := h - footer_h - 56
	app.box(x, y, tw, 34, 17, c_raised)
	app.label(x + 16, y + 9, app.toast, fs_small, c_text)
}

fn (mut app App) handle(e &gg.Event) {
	match e.typ {
		.mouse_move {
			app.hover = app.containers_row_at(int(e.mouse_x), int(e.mouse_y))
		}
		.mouse_down {
			app.on_click(int(e.mouse_x), int(e.mouse_y))
		}
		.mouse_scroll {
			app.on_scroll(int(e.scroll_y))
		}
		.key_down {
			app.on_key(e.key_code)
		}
		else {}
	}
}

fn (mut app App) on_click(mx int, my int) {
	if app.click_sidebar(mx, my) {
		return
	}
	if app.click_action(mx, my) {
		return
	}
	if app.click_tab(mx, my) {
		return
	}
	app.click_row(mx, my)
}

fn (mut app App) on_scroll(dy int) {
	if app.store.count() == 0 {
		app.scroll = 0
		return
	}
	app.scroll += dy
	visible := app.visible_rows()
	mut max := app.store.count() - visible
	if max < 0 {
		max = 0
	}
	if app.scroll < 0 {
		app.scroll = 0
	}
	if app.scroll > max {
		app.scroll = max
	}
}

fn (mut app App) on_key(k gg.KeyCode) {
	match k {
		.up {
			app.store.step(-1)
		}
		.down {
			app.store.step(1)
		}
		.left {
			if app.tab > 0 {
				app.tab--
			}
		}
		.right {
			if app.tab < 3 {
				app.tab++
			}
		}
		.escape {
			app.ctx.quit()
		}
		else {}
	}
	app.hover = app.store.selected
	if app.store.selected < app.scroll {
		app.scroll = app.store.selected
	}
	if app.store.selected >= app.scroll + app.visible_rows() {
		app.scroll = app.store.selected - app.visible_rows() + 1
	}
}
