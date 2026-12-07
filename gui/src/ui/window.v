module ui

import gg
import ipc
import os
import state
import time

// Window geometry, in points. One fact per measurement: the views never guess.
pub const win_w = 1440
pub const win_h = 880
pub const min_w = 1400
pub const min_h = 760
pub const sidebar_w = 260
pub const drawer_w = 400
pub const footer_h = 34
pub const header_h = 100
pub const card_head_h = 48
pub const row_h = 56
pub const card_footer_h = 52
pub const card_margin = 24

pub const inter_regular = $embed_file('../../assets/fonts/Inter-Regular.ttf')
pub const inter_semibold = $embed_file('../../assets/fonts/Inter-SemiBold.ttf')

pub enum DialogKind {
	closed
	container
	image
}

pub struct Rect {
pub:
	x int
	y int
	w int
	h int
}

pub struct App {
pub mut:
	ctx             &gg.Context = unsafe { nil }
	backend         ipc.Backend
	store           state.Store
	nav             int
	tab             int
	scroll          int
	hover           int
	side_hover      int
	drawer_open     bool
	images          []ipc.ImageInfo
	image_sel       int
	img_scroll      int
	images_at       time.Time
	images_err      string
	dialog          DialogKind
	dialog_name     string
	dialog_id       string
	poll_ms         int
	last_poll       time.Time
	socket          string
	version         string
	mock            bool
	cjk             string
	toast           string
	toast_at        time.Time
	pal             Palette
	txt             Text
	mode            ThemeMode
	lang            Lang
	dark            bool
	seen_at         time.Time
	appearance_done bool
}

pub fn run(mut backend ipc.Backend, socket string, poll_ms int, mock bool, theme string, lang_flag string, version string) {
	mode := theme_from_flag(theme) or { ThemeMode.auto }
	lang := if lang_flag != '' {
		lang_from_flag(lang_flag) or { detect_lang() }
	} else {
		detect_lang()
	}
	mut app := &App{
		backend:    backend
		poll_ms:    poll_ms
		socket:     socket
		version:    version
		mock:       mock
		mode:       mode
		lang:       lang
		cjk:        cjk_font()
		hover:      -1
		side_hover: -1
		image_sel:  -1
		last_poll:  time.now()
	}
	app.store.selected = -1
	app.dark = system_prefers_dark()
	app.pal = palette_for(mode, app.dark)
	app.txt = text_for(lang)
	app.seen_at = time.now()
	app.ctx = gg.new_context(
		width:             win_w
		height:            win_h
		window_title:      'Capybara'
		bg_color:          app.pal.bg
		frame_fn:          frame_cb
		event_fn:          event_cb
		user_data:         voidptr(app)
		min_width:         min_w
		min_height:        min_h
		font_bytes_normal: inter_regular.to_bytes()
		font_bytes_bold:   inter_semibold.to_bytes()
	)
	backend.connect() or { app.note(app.txt.toast_unreachable(socket, err.msg())) }
	// Prime the image list so the sidebar count and the Images view are ready
	// on first open. For the live backend this is one extra Docker call.
	app.refresh_images(true)
	app.ctx.run()
}

fn frame_cb(data voidptr) {
	mut app := unsafe { &App(data) }
	if !app.appearance_done {
		app.appearance_done = true
		$if macos {
			sync_window_appearance(app.effective_dark())
		}
	}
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

fn (app &App) main_x() int {
	return sidebar_w
}

fn (app &App) main_w() int {
	return app.width() - sidebar_w - if app.drawer_open { drawer_w } else { 0 }
}

fn (app &App) drawer_x() int {
	return app.width() - drawer_w
}

fn (app &App) has_selection() bool {
	if app.nav == 1 {
		return app.image_sel >= 0 && app.image_sel < app.images.len
	}
	return app.store.selected >= 0 && app.store.selected < app.store.count()
}

fn (app &App) body_bottom(h int) int {
	return h - footer_h
}

fn (app &App) card_rect(h int) Rect {
	return Rect{
		x: sidebar_w + card_margin
		y: header_h + card_margin
		w: app.main_w() - 2 * card_margin
		h: h - footer_h - header_h - 2 * card_margin
	}
}

fn (app &App) effective_dark() bool {
	return match app.mode {
		.dark { true }
		.light { false }
		.auto { app.dark }
	}
}

fn (mut app App) poll() {
	if app.mode == .auto && time.now() - app.seen_at > 3 * time.second {
		app.seen_at = time.now()
		dark := system_prefers_dark()
		if dark != app.dark {
			app.dark = dark
			app.pal = palette_for(.auto, dark)
			app.ctx.set_bg_color(app.pal.bg)
			$if macos {
				sync_window_appearance(app.effective_dark())
			}
		}
	}
	if app.nav == 1 {
		app.refresh_images(false)
		if time.now() - app.last_poll < 5 * time.second {
			return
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
	if app.drawer_open && app.store.count() == 0 {
		app.drawer_open = false
	}
}

fn (mut app App) refresh_images(force bool) {
	if !force && time.now() - app.images_at < 3 * time.second {
		return
	}
	app.images_at = time.now()
	imgs := app.backend.images() or {
		app.images = []ipc.ImageInfo{}
		app.images_err = err.msg()
		return
	}
	app.images = imgs
	app.images_err = ''
	if app.image_sel >= app.images.len {
		app.image_sel = if app.images.len > 0 { app.images.len - 1 } else { -1 }
	}
	if app.drawer_open && app.nav == 1 && app.images.len == 0 {
		app.drawer_open = false
	}
}

fn (app &App) selected_image() ?ipc.ImageInfo {
	if app.image_sel < 0 || app.image_sel >= app.images.len {
		return none
	}
	return app.images[app.image_sel]
}

fn (mut app App) draw() {
	w := app.width()
	h := app.height()
	app.ctx.begin()
	app.fill(0, 0, w, h, app.pal.bg)
	app.draw_sidebar(h)
	app.draw_main(h)
	if app.drawer_open {
		app.draw_inspector(h)
	}
	app.draw_footer(w, h)
	app.draw_dialog(w, h)
	if app.toast != '' && time.now() - app.toast_at < 4 * time.second {
		app.draw_toast(w, h)
	}
	app.ctx.end()
}

fn (app &App) engine_color() gg.Color {
	if !app.store.connected {
		return app.pal.red
	}
	return match app.store.page.engine {
		.up { app.pal.green }
		.starting { app.pal.amber }
		.down { app.pal.red }
	}
}

fn (mut app App) draw_footer(w int, h int) {
	cy := h - footer_h / 2
	app.fill(0, h - footer_h, w, footer_h, app.pal.bg)
	app.hline(0, h - footer_h, w, app.pal.border)

	app.dot(pad - 8, cy, 3, app.engine_color())
	app.mid(pad, cy, app.txt.engine_name, fs_11, app.pal.muted_fg)
	mut x := pad + app.text_w(app.txt.engine_name, fs_11) + 6
	engine := app.txt.engine_word(app.store.page.engine, app.store.connected)
	app.mid(x, cy, engine, fs_11, if app.store.connected { app.pal.fg } else { app.pal.red })
	x += app.text_w(engine, fs_11) + 18

	if app.store.connected {
		pairs := [
			[app.txt.f_mem, '${app.store.engine_mem_mib():.0f} MiB'],
			[app.txt.f_uptime, app.store.engine_uptime_label()],
			[app.txt.f_conns, '${app.store.page.active}'],
		]
		for pair in pairs {
			app.mid(x, cy, pair[0], fs_11, app.pal.muted_fg)
			x += app.text_w(pair[0], fs_11) + 6
			app.mid(x, cy, pair[1], fs_11, app.pal.fg)
			x += app.text_w(pair[1], fs_11) + 18
		}
	} else {
		err := app.clip(app.store.last_error, w - 2 * pad - 320, fs_11)
		app.mid(x, cy, err, fs_11, app.pal.muted_fg)
	}

	poll := '${app.txt.poll_word} ${app.poll_ms} ms'
	poll_w := app.text_w(poll, fs_11)
	app.right_mid(w - pad, cy, poll, fs_11, app.pal.muted_fg)

	if !app.mock {
		sock := '${app.txt.socket_word} ${short_path(app.socket)}'
		room := w - pad - poll_w - 24 - x
		if app.text_w(sock, fs_11) <= room {
			app.right_mid(w - pad - poll_w - 24, cy, sock, fs_11, app.pal.muted_fg)
		}
	}
}

// short_path folds the home directory the way the CLI prints paths.
fn short_path(path string) string {
	home := os.getenv('HOME')
	if home != '' && path.starts_with(home) {
		return '~' + path[home.len..]
	}
	return path
}

fn (mut app App) draw_toast(w int, h int) {
	main_w := app.main_w()
	msg := app.clip(app.toast, main_w - 2 * card_margin - 36, fs_13)
	tw := app.text_w(msg, fs_13) + 36
	x := app.main_x() + (main_w - tw) / 2
	y := h - footer_h - 64
	app.box(x, y, tw, 40, 8, app.pal.card)
	app.frame(x, y, tw, 40, 8, app.pal.border)
	app.mid(x + 18, y + 20, msg, fs_13, app.pal.fg)
	_ = w
}

// ---------------------------------------------------------------------------
// Delete confirmation, in the shadcn AlertDialog shape.
// ---------------------------------------------------------------------------

fn (app &App) dialog_rect() Rect {
	w := 480
	h := 240
	x := (app.width() - w) / 2
	y := (app.height() - h) / 2 - 24
	return Rect{
		x: x
		y: y
		w: w
		h: h
	}
}

fn (app &App) dialog_buttons() (Rect, Rect) {
	r := app.dialog_rect()
	del_w := app.text_w_bold(app.txt.delete_word, fs_14) + 30
	cancel_w := app.text_w_bold(app.txt.cancel_word, fs_14) + 30
	y := r.y + r.h - 28 - 40
	del := Rect{
		x: r.x + r.w - 28 - del_w
		y: y
		w: del_w
		h: 40
	}
	cancel := Rect{
		x: del.x - 10 - cancel_w
		y: y
		w: cancel_w
		h: 40
	}
	return cancel, del
}

fn (mut app App) draw_dialog(w int, h int) {
	if app.dialog == .closed {
		return
	}
	r := app.dialog_rect()
	app.fill(0, 0, w, h, app.pal.overlay)
	app.box(r.x, r.y, r.w, r.h, 8, app.pal.card)
	app.frame(r.x, r.y, r.w, r.h, 8, app.pal.border)

	title := if app.dialog == .container {
		app.txt.dlg_container_title
	} else {
		app.txt.dlg_image_title
	}
	app.strong(r.x + 28, r.y + 26, title, fs_18, app.pal.fg)
	detail := if app.dialog == .container {
		app.txt.dlg_container_detail(app.dialog_name)
	} else {
		app.txt.dlg_image_detail(app.dialog_name)
	}
	app.paragraph(r.x + 28, r.y + 62, detail, r.w - 56, fs_14, app.pal.muted_fg, 21)

	cancel, del := app.dialog_buttons()
	app.frame(cancel.x, cancel.y, cancel.w, cancel.h, 8, app.pal.border)
	app.mid_strong(cancel.x + 15, cancel.y + cancel.h / 2, app.txt.cancel_word, fs_14,
		app.pal.fg)
	app.box(del.x, del.y, del.w, del.h, 8, app.pal.destructive)
	app.mid_strong(del.x + 15, del.y + del.h / 2, app.txt.delete_word, fs_14,
		app.pal.danger_fg)
}

fn (mut app App) click_dialog(mx int, my int) {
	cancel, del := app.dialog_buttons()
	if mx >= cancel.x && mx <= cancel.x + cancel.w && my >= cancel.y && my <= cancel.y + cancel.h {
		app.dialog = .closed
		return
	}
	if mx >= del.x && mx <= del.x + del.w && my >= del.y && my <= del.y + del.h {
		app.confirm_delete()
	}
}

fn (mut app App) confirm_delete() {
	kind := app.dialog
	name := app.dialog_name
	id := app.dialog_id
	app.dialog = .closed
	app.drawer_open = false
	match kind {
		.container {
			app.backend.remove_container(name) or {
				app.note(app.txt.toast_delete_failed(name, err.msg()))
				return
			}
			app.note(app.txt.toast_deleted(name))
			app.last_poll = time.unix(0)
		}
		.image {
			app.backend.remove_image(id) or {
				app.note(app.txt.toast_delete_failed(name, err.msg()))
				return
			}
			app.note(app.txt.toast_deleted(name))
			app.images_at = time.unix(0)
		}
		else {}
	}
}

fn (mut app App) request_delete() {
	if app.nav == 1 {
		img := app.selected_image() or {
			app.note(app.txt.toast_select_first())
			return
		}
		app.dialog = .image
		app.dialog_name = image_title(img)
		app.dialog_id = img.id
	} else {
		c := app.store.selected_info() or {
			app.note(app.txt.toast_select_first())
			return
		}
		app.dialog = .container
		app.dialog_name = c.name_str()
		app.dialog_id = ''
	}
}

// ---------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------

fn (mut app App) handle(e &gg.Event) {
	match e.typ {
		.mouse_move {
			mx := int(e.mouse_x)
			my := int(e.mouse_y)
			app.hover = app.row_at(mx, my)
			app.side_hover = if mx < sidebar_w { app.sidebar_hover_at(mx, my) } else { -1 }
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
	if app.dialog != .closed {
		app.click_dialog(mx, my)
		return
	}
	if app.click_sidebar(mx, my) {
		return
	}
	if app.drawer_open && app.click_drawer(mx, my) {
		return
	}
	if app.click_details(mx, my) {
		return
	}
	app.click_row(mx, my)
}

fn (mut app App) on_scroll(dy int) {
	if app.nav == 1 {
		count := app.images.len
		if count == 0 {
			app.img_scroll = 0
			return
		}
		app.img_scroll += dy
		max := if count - app.visible_rows() > 0 { count - app.visible_rows() } else { 0 }
		if app.img_scroll < 0 {
			app.img_scroll = 0
		}
		if app.img_scroll > max {
			app.img_scroll = max
		}
		return
	}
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
	if app.dialog != .closed {
		if k == .escape {
			app.dialog = .closed
		}
		return
	}
	if k == .escape && app.drawer_open {
		app.drawer_open = false
		return
	}
	match k {
		.up {
			if app.nav == 1 {
				app.step_image(-1)
			} else {
				app.store.step(-1)
			}
		}
		.down {
			if app.nav == 1 {
				app.step_image(1)
			} else {
				app.store.step(1)
			}
		}
		.left {
			if app.nav == 0 && app.tab > 0 {
				app.tab--
			}
		}
		.right {
			if app.nav == 0 && app.tab < 2 {
				app.tab++
			}
		}
		.escape {
			app.ctx.quit()
		}
		else {}
	}
	if app.nav == 1 {
		app.hover = app.image_sel
	} else {
		app.hover = app.store.selected
	}
}

fn (mut app App) step_image(delta int) {
	if app.images.len == 0 {
		app.image_sel = 0
		return
	}
	mut next := app.image_sel + delta
	if next < 0 {
		next = 0
	}
	if next >= app.images.len {
		next = app.images.len - 1
	}
	app.image_sel = next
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
	$if macos {
		sync_window_appearance(app.effective_dark())
	}
}

fn (mut app App) toggle_lang() {
	app.lang = if app.lang == .zh { Lang.en } else { Lang.zh }
	app.txt = text_for(app.lang)
}
