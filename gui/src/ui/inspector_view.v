module ui

fn (mut app App) draw_inspector(w int, h int) {
	x := sidebar_w
	top := h - footer_h - inspector_h
	app.fill(x, top, w - x, inspector_h, app.pal.panel)
	app.hline(x, top, w - x, app.pal.line)

	c := app.store.selected_info() or {
		app.label(x + pad + 8, top + 20, app.txt.select_hint, fs_body, app.pal.faint)
		app.label(x + pad + 8, top + 44, app.txt.select_detail, fs_small, app.pal.faint)
		return
	}

	app.strong(x + pad + 8, top + 16, c.name_str(), fs_body + 1, app.pal.text)
	app.label(x + pad + 8, top + 36, c.image_str(), fs_small, app.pal.faint)
	app.draw_tabs(w, top)

	body_x := x + pad + 8
	body_y := top + 78
	match app.tab {
		0 {
			app.label(body_x, body_y, app.txt.logs_title, fs_body, app.pal.dim)
			app.label(body_x, body_y + 22, app.txt.logs_detail, fs_small, app.pal.faint)
		}
		1 {
			app.field(body_x, body_y, app.txt.f_id, c.short_id())
			app.field(body_x + 170, body_y, app.txt.f_state, app.txt.state_word(c))
			app.field(body_x + 340, body_y, app.txt.f_ports, c.port_label())
			app.field(body_x + 510, body_y, app.txt.f_uptime, c.uptime_label())
		}
		2 {
			app.field(body_x, body_y, app.txt.f_cpu, '${c.cpu_percent():.1f}%')
			app.field(body_x + 170, body_y, app.txt.f_mem, '${c.mem_mib():.0f} MiB')
			app.field(body_x + 340, body_y, app.txt.f_rx, '${c.net_rx_kb} KiB')
			app.field(body_x + 510, body_y, app.txt.f_tx, '${c.net_tx_kb} KiB')
			app.field(body_x, body_y + 34, app.txt.f_host_port, '${c.host_port}')
			app.field(body_x + 170, body_y + 34, app.txt.f_guest_port, '${c.guest_port}')
		}
		else {
			app.label(body_x, body_y, app.txt.term_title, fs_body, app.pal.dim)
			app.label(body_x, body_y + 22, app.txt.term_detail, fs_small, app.pal.faint)
		}
	}
}

fn (mut app App) field(x int, y int, key string, value string) {
	app.label(x, y, key, fs_small, app.pal.faint)
	app.label(x, y + 15, value, fs_body, app.pal.text)
}

fn (mut app App) draw_tabs(w int, top int) {
	rects := app.tab_rects(w, top)
	for i, t in app.txt.tabs {
		r := rects[i]
		if app.tab == i {
			app.box(r.x, r.y, r.w, r.h, 13, app.pal.accent)
			app.label(r.x + 12, r.y + 5, t, fs_small, app.pal.text)
		} else {
			app.box(r.x, r.y, r.w, r.h, 13, app.pal.raised)
			app.label(r.x + 12, r.y + 5, t, fs_small, app.pal.dim)
		}
	}
}

fn (app &App) tab_rects(w int, top int) [4]Rect {
	mut widths := [0, 0, 0, 0]!
	for i in 0 .. app.txt.tabs.len {
		widths[i] = app.ctx.text_width(app.txt.tabs[i]) + 24
	}
	mut rects := [4]Rect{}
	mut right := w - pad - 8
	for i := app.txt.tabs.len - 1; i >= 0; i-- {
		right -= widths[i]
		rects[i] = Rect{
			x: right
			y: top + 14
			w: widths[i]
			h: 26
		}
		right -= 6
	}
	return rects
}

fn (mut app App) click_tab(mx int, my int) bool {
	w := app.width()
	h := app.height()
	top := h - footer_h - inspector_h
	rects := app.tab_rects(w, top)
	for i in 0 .. 4 {
		r := rects[i]
		if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
			app.tab = i
			return true
		}
	}
	return false
}
