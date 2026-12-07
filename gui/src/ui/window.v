module ui

import gg
import ipc
import state
import time

// Window geometry. The views take these as facts instead of measuring each
// other, so a resize stays a subtraction.
pub const win_w = 1280
pub const win_h = 800
pub const topbar_h = 60
pub const footer_h = 30
pub const sidebar_w = 232
pub const rail_w = 320
pub const page_h = 84
pub const head_h = 36
pub const row_h = 44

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
	version   string
	mock      bool
	toast     string
	toast_at  time.Time
	pal       Palette
	txt       Text
	mode      ThemeMode
	lang      Lang
	dark      bool
	seen_at   time.Time
}

pub fn run(mut backend ipc.Backend, socket string, poll_ms int, mock bool, fallback bool, theme string, lang_flag string, version string) {
	mode := theme_from_flag(theme) or { ThemeMode.auto }
	lang := if lang_flag != '' {
		lang_from_flag(lang_flag) or { detect_lang() }
	} else {
		detect_lang()
	}
	mut app := &App{
		backend:   backend
		poll_ms:   poll_ms
		socket:    socket
		version:   version
		mock:      mock
		mode:      mode
		lang:      lang
		last_poll: time.now()
	}
	app.dark = system_prefers_dark()
	app.pal = palette_for(mode, app.dark)
	app.txt = text_for(lang)
	app.seen_at = time.now()
	app.ctx = gg.new_context(
		width:        win_w
		height:       win_h
		window_title: 'Capybara'
		bg_color:     app.pal.bg
		frame_fn:     frame_cb
		event_fn:     event_cb
		user_data:    voidptr(app)
		min_width:    1080
		min_height:   640
	)
	backend.connect() or { app.note(app.txt.toast_unreachable(socket, err.msg())) }
	if fallback {
		app.note(app.txt.toast_fallback(socket))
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

fn (app &App) content_x() int {
	return sidebar_w
}

fn (app &App) content_w() int {
	return app.width() - sidebar_w - rail_w
}

fn (app &App) rail_x() int {
	return app.width() - rail_w
}

fn (mut app App) poll() {
	if app.mode == .auto && time.now() - app.seen_at > 3 * time.second {
		app.seen_at = time.now()
		dark := system_prefers_dark()
		if dark != app.dark {
			app.dark = dark
			app.pal = palette_for(.auto, dark)
			app.ctx.set_bg_color(app.pal.bg)
		}
	}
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
	app.fill(0, 0, w, h, app.pal.bg)
	app.draw_topbar(w)
	app.draw_sidebar(h)
	app.draw_containers(h)
	app.draw_inspector(h)
	app.draw_footer(w, h)
	if app.toast != '' && time.now() - app.toast_at < 3 * time.second {
		app.draw_toast(w, h)
	}
	app.ctx.end()
}

fn (mut app App) draw_topbar(w int) {
	app.fill(0, 0, w, topbar_h, app.pal.surface)
	app.hline(0, topbar_h - 1, w, app.pal.line)
	app.draw_logo(20, 16, 28)
	app.strong(60, 14, 'Capybara', fs_16, app.pal.text)
	app.label(60, 34, app.txt.tagline, fs_11, app.pal.faint)

	// right cluster, laid out from the right edge back
	engine := app.txt.engine_word(app.store.page.engine, app.store.connected)
	engine_color := if app.store.connected && app.store.page.engine == .up {
		app.pal.green
	} else if app.store.connected {
		app.pal.amber
	} else {
		app.pal.red
	}
	mut right := w - pad
	chip_w := app.width_of(engine) + 40
	app.chip(right - chip_w, 16, chip_w, 28, app.pal.raised)
	app.dot(right - chip_w + 16, 30, engine_color)
	app.label(right - chip_w + 28, 22, engine, fs_12, app.pal.text)
	right -= chip_w + gap

	if app.mock {
		mw := app.width_of(app.txt.mock_word) + 24
		app.chip(right - mw, 16, mw, 28, app.pal.brand_soft)
		app.label(right - mw + 12, 22, app.txt.mock_word, fs_11, app.pal.brand)
		right -= mw + gap
	}

	summary := app.txt.summary(app.store.count(), app.store.running())
	app.right_label(right - gap, 22, summary, fs_12, app.pal.faint)
}

fn (mut app App) chip(x int, y int, w int, h int, c gg.Color) {
	app.box(x, y, w, h, 8, c)
}

fn (mut app App) draw_footer(w int, h int) {
	app.fill(0, h - footer_h, w, footer_h, app.pal.surface)
	app.hline(0, h - footer_h, w, app.pal.line)
	engine_color := if app.store.connected && app.store.page.engine == .up {
		app.pal.green
	} else if app.store.connected {
		app.pal.amber
	} else {
		app.pal.red
	}
	app.dot(pad + 6, h - footer_h / 2, engine_color)
	text := if app.store.connected {
		app.txt.footer(app.txt.engine_word(app.store.page.engine, true),
			app.store.engine_cpu_percent(), app.store.engine_mem_mib(),
			app.store.engine_uptime_label())
	} else {
		app.txt.footer_unreachable(app.store.last_error)
	}
	app.label(pad + 16, h - footer_h / 2 - 7, text, fs_11, app.pal.dim)
	app.label(pad + 16 + app.width_of(text) + 18, h - footer_h / 2 - 7, '·', fs_11, app.pal.faint)
	app.label(pad + 16 + app.width_of(text) + 28, h - footer_h / 2 - 7,
		'${app.txt.socket_word} ${app.socket}', fs_11, app.pal.faint)
	app.right_label(w - pad, h - footer_h / 2 - 7, '${app.txt.poll_word} ${app.poll_ms} ms', fs_11,
		app.pal.faint)
}

fn (mut app App) draw_toast(w int, h int) {
	tw := app.ctx.text_width(app.toast) + 32
	x := (w - tw) / 2
	y := h - footer_h - 52
	app.box(x, y, tw, 34, 10, app.pal.raised)
	app.label(x + 16, y + 9, app.toast, fs_12, app.pal.text)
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

fn (mut app App) cycle_theme() {
	app.mode = match app.mode {
		.auto { ThemeMode.light }
		.light { ThemeMode.dark }
		.dark { ThemeMode.auto }
	}

	app.dark = system_prefers_dark()
	app.pal = palette_for(app.mode, app.dark)
	app.ctx.set_bg_color(app.pal.bg)
}

fn (mut app App) toggle_lang() {
	app.lang = if app.lang == .zh { Lang.en } else { Lang.zh }
	app.txt = text_for(app.lang)
}
