module ui

import ipc

// A right-side detail drawer, closed until a row is selected. It is not modal:
// the table stays usable, the drawer only occupies the width it needs.

fn (app &App) drawer_close_rect() Rect {
	return Rect{
		x: app.drawer_x() + drawer_w - 28 - 32
		y: 20
		w: 32
		h: 32
	}
}

fn (mut app App) draw_inspector(h int) {
	x := app.drawer_x()
	app.fill(x, 0, drawer_w, h - footer_h, app.pal.card)
	app.vline(x, 0, h - footer_h, app.pal.border)
	app.draw_drawer_close()

	if app.nav == 1 {
		app.draw_image_drawer(x, h)
		return
	}
	c := app.store.selected_info() or {
		app.strong(x + 28, 24, app.txt.no_selection_title, fs_16, app.pal.fg)
		app.paragraph(x + 28, 58, app.txt.no_selection_detail, drawer_w - 56, fs_13,
			app.pal.muted_fg, 20)
		return
	}

	app.strong(x + 28, 24, app.clip(c.name_str(), drawer_w - 130, fs_18), fs_18, app.pal.fg)
	app.mono(x + 28, 56, app.clip(c.image_str(), drawer_w - 210, fs_13), fs_13, app.pal.muted_fg)
	app.inspector_state_badge(x, c)
	app.hline(x + 1, 96, drawer_w - 1, app.pal.border)
	app.draw_drawer_tabs(x)

	match app.tab {
		0 { app.container_overview(x, c) }
		1 { app.drawer_empty_tab(x, app.txt.logs_title, app.txt.logs_detail) }
		else { app.drawer_empty_tab(x, app.txt.term_title, app.txt.term_detail) }
	}
	app.draw_drawer_actions(x, h)
}

fn (mut app App) draw_drawer_close() {
	r := app.drawer_close_rect()
	cx := r.x + r.w / 2
	cy := r.y + r.h / 2
	col := app.pal.muted_fg
	app.ctx.draw_line(f32(cx - 7), f32(cy - 7), f32(cx + 7), f32(cy + 7), col)
	app.ctx.draw_line(f32(cx + 7), f32(cy - 7), f32(cx - 7), f32(cy + 7), col)
}

fn (mut app App) inspector_state_badge(x int, c ipc.ContainerInfo) {
	label := app.txt.state_word(c)
	w := app.text_w_bold(label, fs_12) + 34
	app.state_badge(x + drawer_w - 28 - w, 68, c)
}

fn (app &App) tab_rects() [3]Rect {
	list_x := app.drawer_x() + 28
	list_y := 112
	list_w := drawer_w - 56
	cell := (list_w - 8) / 3
	mut rects := [3]Rect{}
	for i in 0 .. 3 {
		rects[i] = Rect{
			x: list_x + 4 + i * cell
			y: list_y + 4
			w: cell
			h: 36
		}
	}
	return rects
}

fn (mut app App) draw_drawer_tabs(x int) {
	app.box(x + 28, 112, drawer_w - 56, 44, 9, app.pal.muted)
	rects := app.tab_rects()
	for i in 0 .. 3 {
		r := rects[i]
		if i == app.tab {
			app.box(r.x, r.y, r.w, r.h, 7, app.pal.card)
			app.frame(r.x, r.y, r.w, r.h, 7, app.pal.border)
			tw := app.text_w_bold(app.txt.tabs[i], fs_13)
			app.mid_strong(r.x + (r.w - tw) / 2, r.y + r.h / 2, app.txt.tabs[i], fs_13,
				app.pal.fg)
		} else {
			tw := app.text_w(app.txt.tabs[i], fs_13)
			app.mid(r.x + (r.w - tw) / 2, r.y + r.h / 2, app.txt.tabs[i], fs_13, app.pal.muted_fg)
		}
	}
}

fn (mut app App) metric_card(x int, y int, w int, label string, value string) {
	app.box(x, y, w, 84, 9, app.pal.muted)
	app.label(x + 14, y + 12, label, fs_12, app.pal.muted_fg)
	app.mono(x + 14, y + 36, value, fs_24, app.pal.fg)
}

fn (mut app App) container_overview(x int, c ipc.ContainerInfo) {
	cell_w := (drawer_w - 56 - 12) / 2
	x1 := x + 28
	x2 := x1 + cell_w + 12
	app.metric_card(x1, 176, cell_w, app.txt.f_cpu, '${c.cpu_percent():.1f}%')
	app.metric_card(x2, 176, cell_w, app.txt.f_mem, '${c.mem_mib():.0f} MiB')
	app.metric_card(x1, 272, cell_w, app.txt.f_rx, '${c.net_rx_kb} KiB')
	app.metric_card(x2, 272, cell_w, app.txt.f_tx, '${c.net_tx_kb} KiB')

	app.hline(x + 28, 372, drawer_w - 56, app.pal.border)
	app.kv_row(x + 28, 382, drawer_w - 56, app.txt.f_id, c.short_id())
	app.kv_row(x + 28, 422, drawer_w - 56, app.txt.cols[1], c.image_str())
	app.kv_row(x + 28, 462, drawer_w - 56, app.txt.f_uptime, c.uptime_label())
	app.kv_row(x + 28, 502, drawer_w - 56, app.txt.f_host_port, '${c.host_port}')
	app.kv_row(x + 28, 542, drawer_w - 56, app.txt.f_guest_port, '${c.guest_port}')
}

fn (mut app App) kv_row(x int, y int, w int, label string, value string) {
	app.mid(x, y + 20, label, fs_12, app.pal.muted_fg)
	app.mono_right_mid(x + w, y + 20, app.clip(value, w - 120, fs_14), fs_14, app.pal.fg)
	app.hline(x, y + 40, w, app.pal.border)
}

fn (mut app App) drawer_empty_tab(x int, title string, detail string) {
	app.strong(x + 28, 176, title, fs_15, app.pal.fg)
	app.paragraph(x + 28, 206, detail, drawer_w - 56, fs_13, app.pal.muted_fg, 20)
}

fn (mut app App) draw_image_drawer(x int, h int) {
	img := app.selected_image() or {
		app.strong(x + 28, 24, app.txt.no_image_selection_title, fs_16, app.pal.fg)
		app.paragraph(x + 28, 58, app.txt.no_image_selection_detail, drawer_w - 56, fs_13,
			app.pal.muted_fg, 20)
		return
	}
	tag := image_title(img)
	color := if img.tags.len > 0 { app.pal.fg } else { app.pal.muted_fg }
	app.strong(x + 28, 24, app.clip(tag, drawer_w - 130, fs_18), fs_18, color)
	app.label(x + 28, 56, app.txt.image_word, fs_13, app.pal.muted_fg)
	app.hline(x + 1, 96, drawer_w - 1, app.pal.border)

	cell_w := (drawer_w - 56 - 12) / 2
	app.metric_card(x + 28, 112, cell_w, app.txt.f_size, human_size(img.size))
	app.metric_card(x + 28 + cell_w + 12, 112, cell_w, app.txt.f_created, age_label(img.created))

	app.hline(x + 28, 212, drawer_w - 56, app.pal.border)
	app.kv_row(x + 28, 222, drawer_w - 56, app.txt.f_id, image_short_id(img.id))
	tags := if img.tags.len > 0 { img.tags.join(', ') } else { '<none>' }
	app.kv_row(x + 28, 262, drawer_w - 56, app.txt.f_tags, tags)
	app.draw_drawer_actions(x, h)
}

fn (app &App) drawer_action_labels() []string {
	if app.nav == 1 {
		return [app.txt.delete_word]
	}
	return [app.txt.btn[0], app.txt.btn[1], app.txt.btn[2], app.txt.delete_word]
}

fn (app &App) drawer_action_styles() []ButtonStyle {
	if app.nav == 1 {
		return [ButtonStyle.danger]
	}
	return [ButtonStyle.primary, ButtonStyle.outline, ButtonStyle.outline, ButtonStyle.danger]
}

fn (app &App) drawer_action_enabled() []bool {
	if app.nav == 1 {
		return [app.image_sel >= 0 && app.image_sel < app.images.len]
	}
	c := app.store.selected_info() or { return [false, false, false, false] }
	running := c.state_enum() == .running
	return [!running, running, running, true]
}

fn (app &App) drawer_action_rects() []Rect {
	labels := app.drawer_action_labels()
	n := labels.len
	mut rects := []Rect{len: n}
	mut right := app.drawer_x() + drawer_w - 28
	y := app.height() - footer_h - 20 - 42
	for i := n - 1; i >= 0; i-- {
		w := app.text_w_bold(labels[i], fs_14) + 30
		rects[i] = Rect{
			x: right - w
			y: y
			w: w
			h: 42
		}
		right -= w + 10
	}
	return rects
}

fn (mut app App) draw_drawer_actions(x int, h int) {
	app.hline(x + 28, h - footer_h - 82, drawer_w - 56, app.pal.border)
	labels := app.drawer_action_labels()
	styles := app.drawer_action_styles()
	enabled := app.drawer_action_enabled()
	rects := app.drawer_action_rects()
	for i in 0 .. labels.len {
		app.draw_button(rects[i], labels[i], styles[i], enabled[i])
	}
}

fn (mut app App) click_drawer_actions(mx int, my int) bool {
	rects := app.drawer_action_rects()
	enabled := app.drawer_action_enabled()
	for i in 0 .. rects.len {
		r := rects[i]
		if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
			if !enabled[i] {
				return true
			}
			if app.nav == 1 {
				app.request_delete()
			} else {
				app.run_container_action(i)
			}
			return true
		}
	}
	return false
}

fn (mut app App) click_drawer(mx int, my int) bool {
	if mx < app.drawer_x() {
		return false
	}
	close := app.drawer_close_rect()
	if mx >= close.x && mx <= close.x + close.w && my >= close.y && my <= close.y + close.h {
		app.drawer_open = false
		return true
	}
	if app.nav == 0 {
		rects := app.tab_rects()
		for i in 0 .. 3 {
			r := rects[i]
			if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
				app.tab = i
				return true
			}
		}
	}
	app.click_drawer_actions(mx, my)
	return true
}
