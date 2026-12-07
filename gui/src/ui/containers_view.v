module ui

import ipc
import time

fn (app &App) table_top() int {
	return topbar_h + page_h
}

fn (app &App) rows_top() int {
	return app.table_top() + head_h
}

fn (app &App) visible_rows() int {
	h := app.height() - topbar_h - footer_h - page_h - head_h
	n := h / row_h
	return if n > 0 { n } else { 1 }
}

fn (mut app App) draw_containers(h int) {
	x := app.content_x()
	cw := app.content_w()
	app.fill(x, topbar_h, cw, h - topbar_h - footer_h, app.pal.bg)

	app.strong(x + pad, topbar_h + 24, app.txt.containers_title, fs_22, app.pal.text)
	app.label(x + pad, topbar_h + 54, app.txt.summary(app.store.count(), app.store.running()),
		fs_12, app.pal.faint)
	app.draw_actions(x, cw)

	head_y := app.table_top()
	app.fill(x, head_y, cw, head_h, app.pal.surface)
	app.hline(x, head_y, cw, app.pal.line)
	app.hline(x, head_y + head_h - 1, cw, app.pal.line)
	cols := app.columns()
	app.label(cols.name, head_y + 12, app.txt.cols[0], fs_10, app.pal.faint)
	app.label(cols.image, head_y + 12, app.txt.cols[1], fs_10, app.pal.faint)
	app.label(cols.status, head_y + 12, app.txt.cols[2], fs_10, app.pal.faint)
	app.right_label(cols.cpu, head_y + 12, app.txt.cols[3], fs_10, app.pal.faint)
	app.right_label(cols.mem, head_y + 12, app.txt.cols[4], fs_10, app.pal.faint)
	app.right_label(cols.ports, head_y + 12, app.txt.cols[5], fs_10, app.pal.faint)

	if app.store.count() == 0 {
		app.empty_state(x, cw, h)
		return
	}
	for i in 0 .. app.visible_rows() {
		idx := app.scroll + i
		c := app.store.at(idx) or { continue }
		row_y := app.rows_top() + i * row_h
		if idx == app.store.selected {
			app.fill(x, row_y, cw, row_h, app.pal.sel)
			app.fill(x, row_y, 3, row_h, app.pal.brand)
		} else if idx == app.hover {
			app.fill(x, row_y, cw, row_h, app.pal.raised)
		}
		app.hline(x, row_y + row_h - 1, cw, app.pal.line)
		app.draw_row(c, row_y)
	}
}

fn (mut app App) draw_row(c ipc.ContainerInfo, y int) {
	cols := app.columns()
	app.strong(cols.name, y + 13, app.clip(c.name_str(), cols.image - cols.name - 12), fs_13,
		app.pal.text)
	app.label(cols.image, y + 14, app.clip(c.image_str(), cols.status - cols.image - 12), fs_12,
		app.pal.dim)

	mut color := app.pal.faint
	mut soft := app.pal.raised
	match c.state_enum() {
		.running {
			color = app.pal.green
			soft = app.pal.ok_soft
		}
		.paused {
			color = app.pal.amber
			soft = app.pal.warn_soft
		}
		.stopped {
			color = app.pal.dim
			soft = app.pal.raised
		}
	}

	label_w := app.width_of(app.txt.state_word(c))
	pill_w := label_w + 30
	app.box(cols.status, y + 12, pill_w, 20, 10, soft)
	app.dot(cols.status + 10, y + 22, color)
	app.label(cols.status + 18, y + 15, app.txt.state_word(c), fs_11, color)

	cpu := if c.is_running() { '${c.cpu_percent():.1f}%' } else { '—' }
	mem := if c.is_running() { '${c.mem_mib():.0f} MiB' } else { '—' }
	app.right_mono(cols.cpu, y + 14, cpu, fs_12, app.pal.text)
	app.right_mono(cols.mem, y + 14, mem, fs_12, app.pal.text)
	app.right_mono(cols.ports, y + 14, c.port_label(), fs_12, app.pal.dim)
}

struct Columns {
pub:
	name   int
	image  int
	status int
	cpu    int
	mem    int
	ports  int
}

fn (app &App) columns() Columns {
	x := app.content_x()
	cw := app.content_w()
	return Columns{
		name:   x + pad
		image:  x + 190
		status: x + 360
		cpu:    x + cw - 240
		mem:    x + cw - 160
		ports:  x + cw - pad
	}
}

fn (mut app App) draw_actions(x int, cw int) {
	labels := [app.txt.btn[2], app.txt.btn[1], app.txt.btn[0]] // kill, stop, start
	mut bx := x + cw - pad
	for i, label in labels {
		bw := app.width_of(label) + 34
		bx -= bw
		y := topbar_h + 26
		if i == 2 {
			app.box(bx, y, bw, 32, 8, app.pal.brand)
			app.strong(bx + 17, y + 8, label, fs_12, app.pal.white)
		} else {
			app.frame(bx, y, bw, 32, 8, app.pal.line)
			app.label(bx + 17, y + 8, label, fs_12, app.pal.dim)
		}
		bx -= gap
	}
}

fn (mut app App) action_rects(w int) [3]Rect {
	x := app.content_x()
	cw := app.content_w()
	mut rects := [3]Rect{}
	labels := [app.txt.btn[2], app.txt.btn[1], app.txt.btn[0]]
	mut bx := x + cw - pad
	for i, label in labels {
		bw := app.width_of(label) + 34
		bx -= bw
		rects[i] = Rect{
			x: bx
			y: topbar_h + 26
			w: bw
			h: 32
		}
		bx -= gap
	}
	_ = w
	return rects
}

fn (mut app App) click_action(mx int, my int) bool {
	rects := app.action_rects(app.width())
	for i in 0 .. 3 {
		r := rects[i]
		if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
			// rects run kill, stop, start; the command order runs start, stop, kill
			app.run_action(2 - i)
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

fn (mut app App) empty_state(x int, cw int, h int) {
	cx := x + cw / 2
	cy := (app.rows_top() + h - footer_h) / 2
	app.label(cx - app.width_of(app.txt.no_containers) / 2, cy, app.txt.no_containers, fs_13,
		app.pal.faint)
	app.label(cx - app.width_of(app.txt.empty_hint) / 2, cy + 20, app.txt.empty_hint, fs_11,
		app.pal.faint)
}

fn (mut app App) containers_row_at(mx int, my int) int {
	x := app.content_x()
	cw := app.content_w()
	if mx < x || mx > x + cw {
		return app.hover
	}
	top := app.rows_top()
	if my < top || my > app.height() - footer_h {
		return app.hover
	}
	i := (my - top) / row_h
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
