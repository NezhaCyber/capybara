module ui

import ipc
import time

pub enum ButtonStyle {
	primary
	outline
	danger
	destructive
}

fn (app &App) visible_rows() int {
	card := app.card_rect(app.height())
	n := (card.h - card_head_h - card_footer_h) / row_h
	return if n > 0 { n } else { 1 }
}

fn (app &App) table_top(card Rect) int {
	return card.y + card_head_h
}

fn (mut app App) draw_main(h int) {
	app.draw_page_header()
	card := app.card_rect(h)
	app.box(card.x, card.y, card.w, card.h, 10, app.pal.card)
	app.frame(card.x, card.y, card.w, card.h, 10, app.pal.border)
	if app.nav == 1 {
		app.draw_images(card)
	} else {
		app.draw_containers(card)
	}
}

// ---------------------------------------------------------------------------
// Page header band: title, description, stats and the Details toggle.
// ---------------------------------------------------------------------------

fn (mut app App) draw_page_header() {
	x := app.main_x()
	w := app.main_w()
	app.fill(x, 0, w, header_h, app.pal.header_bg)
	app.hline(x, header_h - 1, w, app.pal.border)

	title := if app.nav == 1 { app.txt.nav[1] } else { app.txt.nav[0] }
	desc := if app.nav == 1 { app.txt.images_desc } else { app.txt.containers_desc }
	app.strong(x + 32, 20, title, fs_24, app.pal.fg)
	app.label(x + 32, 58, desc, fs_14, app.pal.muted_fg)
	if app.mock {
		app.mock_badge(x + 32 + app.text_w(desc, fs_14) + 14, 67)
	}

	mut right := x + w - 32
	if app.details_visible() {
		r := app.details_rect()
		app.draw_details_button()
		right = r.x - 36
	}
	if app.nav == 1 {
		right = app.stat_group(right, app.txt.disk_word, total_image_size(app.images))
		app.stat_group(right - 40, app.txt.nav[1], '${app.images.len}')
	} else {
		right = app.stat_group(right, app.txt.running_word, '${app.store.running()}')
		app.stat_group(right - 40, app.txt.nav[0], '${app.store.count()}')
	}
}

fn (app &App) stat_group(right int, label string, value string) int {
	w := if app.text_w_bold(value, fs_20) > app.text_w(label, fs_12) {
		app.text_w_bold(value, fs_20)
	} else {
		app.text_w(label, fs_12)
	}
	x := right - w
	app.label(x, 28, label, fs_12, app.pal.muted_fg)
	app.strong(x, 44, value, fs_20, app.pal.fg)
	return x
}

fn total_image_size(images []ipc.ImageInfo) string {
	mut total := i64(0)
	for img in images {
		total += img.size
	}
	return human_size(total)
}

fn (mut app App) mock_badge(x int, cy int) {
	label := app.txt.mock_data
	w := app.text_w_bold(label, fs_12) + 32
	app.box(x, cy - 11, w, 22, 11, app.pal.amber_bg)
	app.frame(x, cy - 11, w, 22, 11, app.pal.amber_border)
	app.dot(x + 11, cy, 2.5, app.pal.amber)
	app.mid_strong(x + 19, cy, label, fs_12, app.pal.amber)
}

fn (app &App) details_visible() bool {
	return app.has_selection() && !app.drawer_open
}

fn (app &App) details_rect() Rect {
	label := app.txt.details_word
	w := app.text_w_bold(label, fs_14) + 32
	right := app.main_x() + app.main_w() - 32
	return Rect{
		x: right - w
		y: 30
		w: w
		h: 40
	}
}

fn (mut app App) draw_details_button() {
	r := app.details_rect()
	label := app.txt.details_word
	app.frame(r.x, r.y, r.w, r.h, 8, app.pal.border)
	app.mid_strong(r.x + (r.w - app.text_w_bold(label, fs_14)) / 2, r.y + r.h / 2, label,
		fs_14, app.pal.fg)
}

fn (mut app App) click_details(mx int, my int) bool {
	if !app.details_visible() {
		return false
	}
	r := app.details_rect()
	if mx < r.x || mx > r.x + r.w || my < r.y || my > r.y + r.h {
		return false
	}
	app.drawer_open = true
	return true
}

fn (mut app App) draw_button(r Rect, label string, style ButtonStyle, enabled bool) {
	if !enabled {
		app.frame(r.x, r.y, r.w, r.h, 8, app.pal.border)
		app.mid_strong(r.x + (r.w - app.text_w_bold(label, fs_14)) / 2, r.y + r.h / 2, label,
			fs_14, app.pal.muted_fg)
		return
	}
	tx := r.x + (r.w - app.text_w_bold(label, fs_14)) / 2
	cy := r.y + r.h / 2
	match style {
		.primary {
			app.box(r.x, r.y, r.w, r.h, 8, app.pal.primary)
			app.mid_strong(tx, cy, label, fs_14, app.pal.primary_fg)
		}
		.outline {
			app.frame(r.x, r.y, r.w, r.h, 8, app.pal.border)
			app.mid_strong(tx, cy, label, fs_14, app.pal.fg)
		}
		.danger {
			app.frame(r.x, r.y, r.w, r.h, 8, app.pal.border)
			app.mid_strong(tx, cy, label, fs_14, app.pal.red)
		}
		.destructive {
			app.box(r.x, r.y, r.w, r.h, 8, app.pal.destructive)
			app.mid_strong(tx, cy, label, fs_14, app.pal.danger_fg)
		}
	}
}

fn (mut app App) run_container_action(index int) {
	c := app.store.selected_info() or {
		app.note(app.txt.toast_select_first())
		return
	}
	if index == 3 {
		app.request_delete()
		return
	}
	cmd := match index {
		0 { ipc.OpCode.start_app }
		1 { ipc.OpCode.stop_app }
		else { ipc.OpCode.kill_app }
	}
	verb := app.txt.btn[index]
	app.backend.command(cmd, c.name_str()) or {
		app.note(app.txt.toast_failed(verb, c.name_str(), err.msg()))
		return
	}
	app.note(app.txt.toast_sent(verb, c.name_str()))
	app.last_poll = time.unix(0)
}

// ---------------------------------------------------------------------------
// Containers table
// ---------------------------------------------------------------------------

struct Columns {
pub:
	name  int
	image int
	state int
	cpu   int
	mem   int
	ports int
}

fn (app &App) container_columns(card Rect) Columns {
	return Columns{
		name:  card.x + 20
		image: card.x + 200
		state: card.x + 340
		cpu:   card.x + card.w - 20 - 190
		mem:   card.x + card.w - 20 - 100
		ports: card.x + card.w - 20
	}
}

fn (mut app App) draw_table_head_bg(card Rect) {
	app.box(card.x + 1, card.y + 1, card.w - 2, card_head_h, 9, app.pal.table_head)
	app.fill(card.x + 1, card.y + card_head_h - 12, card.w - 2, 12, app.pal.table_head)
	app.hline(card.x, card.y + card_head_h, card.w, app.pal.border)
}

fn (mut app App) draw_containers(card Rect) {
	app.draw_table_head_bg(card)
	cols := app.container_columns(card)
	head_cy := card.y + card_head_h / 2
	app.mid_strong(cols.name, head_cy, app.txt.cols[0], fs_12, app.pal.muted_fg)
	app.mid_strong(cols.image, head_cy, app.txt.cols[1], fs_12, app.pal.muted_fg)
	app.mid_strong(cols.state, head_cy, app.txt.cols[2], fs_12, app.pal.muted_fg)
	app.right_mid(cols.cpu, head_cy, app.txt.cols[3], fs_12, app.pal.muted_fg)
	app.right_mid(cols.mem, head_cy, app.txt.cols[4], fs_12, app.pal.muted_fg)
	app.right_mid(cols.ports, head_cy, app.txt.cols[5], fs_12, app.pal.muted_fg)

	if app.store.count() == 0 {
		app.empty_card(card, app.txt.no_containers, app.txt.empty_hint)
		return
	}
	base := app.table_top(card)
	for i in 0 .. app.visible_rows() {
		idx := app.scroll + i
		c := app.store.at(idx) or { continue }
		row_y := base + i * row_h
		if idx == app.store.selected {
			app.fill(card.x + 1, row_y, card.w - 2, row_h, app.pal.selected)
		} else if idx == app.hover {
			app.fill(card.x + 1, row_y, card.w - 2, row_h, app.pal.hover)
		}
		app.draw_container_row(card, c, row_y)
		app.hline(card.x + 20, row_y + row_h - 1, card.w - 40, app.pal.border)
	}
	app.draw_scrollbar(card, app.store.count(), app.scroll)
	app.draw_card_footer(card, app.txt.summary(app.store.count(), app.store.running()),
		app.txt.updated_label(seconds_since(app.last_poll)))
}

fn (mut app App) draw_container_row(card Rect, c ipc.ContainerInfo, y int) {
	cols := app.container_columns(card)
	cy := y + row_h / 2
	app.mid_strong(cols.name, cy - 10, app.clip(c.name_str(), 160, fs_14), fs_14, app.pal.fg)
	app.mono_mid(cols.name, cy + 10, c.short_id(), fs_12, app.pal.muted_fg)
	app.mid(cols.image, cy, app.clip(c.image_str(), 130, fs_13), fs_13, app.pal.muted_fg)
	app.state_badge(cols.state, cy, c)
	cpu := if c.is_running() { '${c.cpu_percent():.1f}%' } else { '—' }
	mem := if c.is_running() { '${c.mem_mib():.0f} MiB' } else { '—' }
	value := if c.is_running() { app.pal.fg } else { app.pal.muted_fg }
	app.mono_right_mid(cols.cpu, cy, cpu, fs_13, value)
	app.mono_right_mid(cols.mem, cy, mem, fs_13, value)
	app.mono_right_mid(cols.ports, cy, c.port_label(), fs_13, app.pal.fg)
}

fn (mut app App) state_badge(x int, cy int, c ipc.ContainerInfo) {
	label := app.txt.state_word(c)
	fg := match c.state_enum() {
		.running { app.pal.green }
		.paused { app.pal.amber }
		.stopped { app.pal.muted_fg }
	}
	bg := match c.state_enum() {
		.running { app.pal.green_bg }
		.paused { app.pal.amber_bg }
		.stopped { app.pal.muted }
	}
	border := match c.state_enum() {
		.running { app.pal.green_border }
		.paused { app.pal.amber_border }
		.stopped { app.pal.border }
	}
	w := app.text_w_bold(label, fs_12) + 34
	h := 24
	app.box(x, cy - h / 2, w, h, 12, bg)
	app.frame(x, cy - h / 2, w, h, 12, border)
	app.dot(x + 12, cy, 3, fg)
	app.mid_strong(x + 20, cy, label, fs_12, fg)
}

fn (mut app App) empty_card(card Rect, title string, hint string) {
	cy := card.y + card_head_h + (card.h - card_head_h) / 2 - 12
	app.mid_strong(card.x + (card.w - app.text_w_bold(title, fs_16)) / 2, cy, title, fs_16,
		app.pal.fg)
	app.mid(card.x + (card.w - app.text_w(hint, fs_13)) / 2, cy + 26, hint, fs_13,
		app.pal.muted_fg)
}

fn (mut app App) draw_scrollbar(card Rect, count int, scroll int) {
	visible := app.visible_rows()
	if count <= visible {
		return
	}
	top := app.table_top(card)
	track := card.h - card_head_h - card_footer_h
	mut thumb := track * visible / count
	if thumb < 36 {
		thumb = 36
	}
	max := count - visible
	offset := if max > 0 { (track - thumb) * scroll / max } else { 0 }
	x := card.x + card.w - 8
	app.box(x, top + offset + 4, 4, thumb - 8, 2, app.pal.muted)
}

fn (mut app App) draw_card_footer(card Rect, left string, right string) {
	y := card.y + card.h - card_footer_h
	app.hline(card.x + 1, y, card.w - 2, app.pal.border)
	app.mid(card.x + 20, y + card_footer_h / 2, left, fs_12, app.pal.muted_fg)
	app.right_mid(card.x + card.w - 20, y + card_footer_h / 2, right, fs_12, app.pal.muted_fg)
}

fn seconds_since(t time.Time) int {
	secs := time.now().unix() - t.unix()
	return if secs < 0 { 0 } else { int(secs) }
}

fn (mut app App) row_at(mx int, my int) int {
	card := app.card_rect(app.height())
	if mx < card.x || mx > card.x + card.w || my < card.y + card_head_h || my > card.y + card.h {
		return -1
	}
	i := (my - (card.y + card_head_h)) / row_h
	if i < 0 || i >= app.visible_rows() {
		return -1
	}
	count := if app.nav == 1 { app.images.len } else { app.store.count() }
	base := if app.nav == 1 { app.img_scroll } else { app.scroll }
	idx := base + i
	if idx >= count {
		return -1
	}
	return idx
}

fn (mut app App) click_row(mx int, my int) bool {
	idx := app.row_at(mx, my)
	if idx < 0 {
		return false
	}
	app.hover = idx
	if app.nav == 1 {
		app.image_sel = idx
	} else {
		app.store.select(idx)
	}
	app.drawer_open = true
	return true
}
