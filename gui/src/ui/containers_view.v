module ui

import ipc
import time

// Table area: toolbar, header row, then rows. The maths lives here so the
// click path and the draw path cannot disagree about where a row is.
fn (app &App) table_body_h(h int) int {
	return h - header_h - footer_h - inspector_h
}

fn (app &App) table_rows_y() int {
	return header_h + toolbar_h + table_head_h
}

fn (app &App) visible_rows() int {
	n := (app.table_body_h(app.height()) - toolbar_h - table_head_h) / row_h
	return if n > 0 { n } else { 1 }
}

fn col_x(x int) [6]int {
	mut cols := [6]int{}
	cols[0] = x + 16
	cols[1] = x + 200
	cols[2] = x + 452
	cols[3] = x + 560
	cols[4] = x + 640
	cols[5] = x + 712
	return cols
}

fn (mut app App) draw_containers(w int, h int) {
	x := sidebar_w
	top := header_h
	app.fill(x, top, w - x, app.table_body_h(h), app.pal.bg)

	app.strong(x + pad + 8, top + 16, app.txt.containers_title, fs_title - 2, app.pal.text)
	app.label(x + pad + 8, top + 38, app.txt.summary(app.store.count(), app.store.running()),
		fs_small, app.pal.faint)
	app.draw_actions(w)

	head_y := top + toolbar_h
	app.fill(x, head_y, w - x, table_head_h, app.pal.panel)
	app.hline(x, head_y + table_head_h - 1, w - x, app.pal.line)
	cols := col_x(x)
	for i, t in app.txt.cols {
		app.label(cols[i] + if i == 0 { 18 } else { 0 }, head_y + 10, t, fs_small, app.pal.faint)
	}

	rows_top := app.table_rows_y()
	if app.store.count() == 0 {
		app.label(x + pad + 8, rows_top + 24, app.txt.no_containers, fs_body, app.pal.faint)
		return
	}
	for i in 0 .. app.visible_rows() {
		idx := app.scroll + i
		c := app.store.at(idx) or { continue }
		row_y := rows_top + i * row_h
		if idx == app.store.selected {
			app.box(x + 8, row_y + 4, w - x - 16, row_h - 8, 8, app.pal.sel)
			app.fill(x + 8, row_y + 4, 3, row_h - 8, app.pal.accent)
		} else if idx == app.hover {
			app.box(x + 8, row_y + 4, w - x - 16, row_h - 8, 8, app.pal.panel)
		}
		app.draw_row(c, row_y, x)
	}
}

fn (mut app App) draw_row(c ipc.ContainerInfo, y int, x int) {
	cols := col_x(x)
	app.strong(cols[0] + 18, y + 13, app.clip(c.name_str(), 160), fs_body, app.pal.text)
	app.label(cols[1], y + 14, app.clip(c.image_str(), 230), fs_body, app.pal.dim)

	state_color := match c.state_enum() {
		.running { app.pal.green }
		.paused { app.pal.amber }
		.stopped { app.pal.faint }
	}
	app.dot(cols[2] + 4, y + 22, state_color)
	app.label(cols[2] + 16, y + 14, app.txt.state_word(c), fs_small, app.pal.dim)

	cpu := if c.is_running() { '${c.cpu_percent():.1f}%' } else { '-' }
	mem := if c.is_running() { '${c.mem_mib():.0f} MiB' } else { '-' }
	app.label(cols[3], y + 14, cpu, fs_small, app.pal.text)
	app.label(cols[4], y + 14, mem, fs_small, app.pal.text)
	app.label(cols[5], y + 14, c.port_label(), fs_small, app.pal.dim)
}

fn (mut app App) draw_actions(w int) {
	for i, l in app.txt.btn {
		r := action_rect(w, i)
		enabled := app.store.count() > 0
		fg := if enabled { app.pal.text } else { app.pal.faint }
		app.box(r.x, r.y, r.w, r.h, 8, app.pal.raised)
		text_w := app.ctx.text_width(l)
		app.label(r.x + (r.w - text_w) / 2, r.y + 7, l, fs_small, fg)
	}
}

fn action_rect(w int, index int) Rect {
	bw := 84
	bx := w - pad - 8 - (index + 1) * bw - (2 - index) * 8
	return Rect{
		x: bx
		y: header_h + 12
		w: bw
		h: 30
	}
}

fn (mut app App) click_action(mx int, my int) bool {
	for i in 0 .. 3 {
		r := action_rect(app.width(), i)
		if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
			app.run_action(i)
			return true
		}
	}
	return false
}

fn (mut app App) run_action(index int) {
	c := app.store.selected_info() or {
		app.note(app.txt.toast_select_first())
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

fn (mut app App) containers_row_at(mx int, my int) int {
	w := app.width()
	h := app.height()
	if mx < sidebar_w || mx > w {
		return app.hover
	}
	rows_top := app.table_rows_y()
	if my < rows_top || my > header_h + app.table_body_h(h) {
		return app.hover
	}
	i := (my - rows_top) / row_h
	if i < 0 || i >= app.visible_rows() {
		return app.hover
	}
	idx := app.scroll + i
	if idx >= app.store.count() {
		return app.hover
	}
	return idx
}

fn (mut app App) click_row(mx int, my int) bool {
	idx := app.containers_row_at(mx, my)
	if idx >= app.store.count() {
		return false
	}
	app.hover = idx
	app.store.select(idx)
	return true
}
