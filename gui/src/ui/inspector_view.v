module ui

fn (mut app App) draw_inspector(w int, h int) {
	x := sidebar_w
	top := h - footer_h - inspector_h
	app.fill(x, top, w - x, inspector_h, c_panel)
	app.hline(x, top, w - x, c_line)

	c := app.store.selected_info() or {
		app.label(x + pad + 8, top + 20, 'select a container to inspect', fs_body, c_faint)
		app.label(x + pad + 8, top + 44, 'the inspector follows the selected row', fs_small, c_faint)
		return
	}

	app.strong(x + pad + 8, top + 16, c.name_str(), fs_body + 1, c_text)
	app.label(x + pad + 8, top + 36, c.image_str(), fs_small, c_faint)
	app.draw_tabs(w, top)

	body_x := x + pad + 8
	body_y := top + 78
	match app.tab {
		0 {
			app.label(body_x, body_y, 'logs are not on the wire yet', fs_body, c_dim)
			app.label(body_x, body_y + 22, 'the daemon writes ~/.capybara/capybara.log; stream_logs has no reply in the binary protocol.',
				fs_small, c_faint)
		}
		1 {
			app.field(body_x, body_y, 'id', c.short_id())
			app.field(body_x + 180, body_y, 'state', c.state_label())
			app.field(body_x + 360, body_y, 'ports', c.port_label())
			app.field(body_x + 540, body_y, 'uptime', c.uptime_label())
		}
		2 {
			app.field(body_x, body_y, 'cpu', '${c.cpu_percent():.1f}%')
			app.field(body_x + 180, body_y, 'mem', '${c.mem_mib():.0f} MiB')
			app.field(body_x + 360, body_y, 'rx', '${c.net_rx_kb} KiB')
			app.field(body_x + 540, body_y, 'tx', '${c.net_tx_kb} KiB')
			app.field(body_x, body_y + 34, 'host port', '${c.host_port}')
			app.field(body_x + 180, body_y + 34, 'guest port', '${c.guest_port}')
		}
		else {
			app.label(body_x, body_y, 'terminal is not wired yet', fs_body, c_dim)
			app.label(body_x, body_y + 22, 'attach needs a TTY channel; the stats socket answers one opcode at a time.',
				fs_small, c_faint)
		}
	}
}

fn (mut app App) field(x int, y int, key string, value string) {
	app.label(x, y, key, fs_small, c_faint)
	app.label(x, y + 15, value, fs_body, c_text)
}

fn (mut app App) draw_tabs(w int, top int) {
	tabs := ['Logs', 'Inspect', 'Stats', 'Terminal']
	rects := app.tab_rects(w, top)
	for i, t in tabs {
		r := rects[i]
		if app.tab == i {
			app.box(r.x, r.y, r.w, r.h, 13, c_accent)
			app.label(r.x + 12, r.y + 5, t, fs_small, c_text)
		} else {
			app.box(r.x, r.y, r.w, r.h, 13, c_raised)
			app.label(r.x + 12, r.y + 5, t, fs_small, c_dim)
		}
	}
}

fn (app &App) tab_rects(w int, top int) [4]Rect {
	tabs := ['Logs', 'Inspect', 'Stats', 'Terminal']
	mut widths := [0, 0, 0, 0]!
	for i in 0 .. tabs.len {
		widths[i] = app.ctx.text_width(tabs[i]) + 24
	}
	mut rects := [4]Rect{}
	mut right := w - pad - 8
	for i := tabs.len - 1; i >= 0; i-- {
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
