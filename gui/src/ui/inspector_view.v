module ui

fn (mut app App) draw_inspector(h int) {
	x := app.rail_x()
	top := topbar_h
	bottom := h - footer_h
	app.fill(x, top, rail_w, bottom - top, app.pal.surface)
	app.vline(x, top, bottom - top, app.pal.line)

	c := app.store.selected_info() or {
		app.label(x + pad, top + 24, app.txt.select_hint, fs_13, app.pal.dim)
		app.label(x + pad, top + 46, app.txt.select_detail, fs_11, app.pal.faint)
		return
	}

	app.strong(x + pad, top + 20, c.name_str(), fs_16, app.pal.text)
	app.label(x + pad, top + 42, c.image_str(), fs_11, app.pal.faint)

	app.draw_segments(x, top)

	body_x := x + pad
	body_y := top + 116
	match app.tab {
		0 {
			app.label(body_x, body_y, app.txt.logs_title, fs_13, app.pal.dim)
			app.label(body_x, body_y + 22, app.txt.logs_detail, fs_11, app.pal.faint)
		}
		1 {
			app.kv(body_x, body_y, app.txt.f_id, c.short_id())
			app.kv(body_x, body_y + 38, app.txt.f_state, app.txt.state_word(c))
			app.kv(body_x, body_y + 76, app.txt.f_ports, c.port_label())
			app.kv(body_x, body_y + 114, app.txt.f_uptime, c.uptime_label())
		}
		2 {
			app.kv(body_x, body_y, app.txt.f_cpu, '${c.cpu_percent():.1f}%')
			app.kv(body_x, body_y + 38, app.txt.f_mem, '${c.mem_mib():.0f} MiB')
			app.kv(body_x, body_y + 76, app.txt.f_rx, '${c.net_rx_kb} KiB')
			app.kv(body_x, body_y + 114, app.txt.f_tx, '${c.net_tx_kb} KiB')
			app.kv(body_x + 160, body_y, app.txt.f_host_port, '${c.host_port}')
			app.kv(body_x + 160, body_y + 38, app.txt.f_guest_port, '${c.guest_port}')
		}
		else {
			app.label(body_x, body_y, app.txt.term_title, fs_13, app.pal.dim)
			app.label(body_x, body_y + 22, app.txt.term_detail, fs_11, app.pal.faint)
		}
	}
}

fn (mut app App) kv(x int, y int, key string, value string) {
	app.label(x, y, key, fs_10, app.pal.faint)
	app.mono(x, y + 15, value, fs_13, app.pal.text)
	app.hline(x, y + 34, rail_w - 2 * pad, app.pal.line)
}

fn (mut app App) draw_segments(x int, top int) {
	rects := app.segment_rects()
	group_w := rects[3].x + rects[3].w - rects[0].x
	app.box(rects[0].x - 4, rects[0].y - 4, group_w + 8, rects[0].h + 8, 8, app.pal.raised)
	for i, t in app.txt.tabs {
		r := rects[i]
		if app.tab == i {
			app.box(r.x, r.y, r.w, r.h, 6, app.pal.surface)
			app.frame(r.x, r.y, r.w, r.h, 6, app.pal.line)
			app.strong(r.x + 10, r.y + 6, t, fs_11, app.pal.text)
		} else {
			app.label(r.x + 10, r.y + 6, t, fs_11, app.pal.dim)
		}
	}
	_ = x
	_ = top
}

fn (app &App) segment_rects() [4]Rect {
	x := app.rail_x() + pad - 4
	y := topbar_h + 66
	w := rail_w - 2 * pad + 8
	h := 28
	gapw := 2
	cell := (w - gapw * 3) / 4
	mut rects := [4]Rect{}
	for i in 0 .. 4 {
		rects[i] = Rect{
			x: x + i * (cell + gapw)
			y: y
			w: cell
			h: h
		}
	}
	// the segmented control background sits under the cells
	return rects
}

fn (mut app App) click_tab(mx int, my int) bool {
	rects := app.segment_rects()
	for i in 0 .. 4 {
		r := rects[i]
		if mx >= r.x - 2 && mx <= r.x + r.w + 2 && my >= r.y && my <= r.y + r.h {
			app.tab = i
			return true
		}
	}
	return false
}
