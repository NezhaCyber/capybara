module ui

fn (mut app App) draw_sidebar(h int) {
	app.fill(0, header_h, sidebar_w, h - header_h - footer_h, c_panel)
	app.ctx.draw_line(f32(sidebar_w) - 1, f32(header_h), f32(sidebar_w) - 1, f32(h - footer_h),
		c_line)

	items := ['Containers', 'Images', 'Volumes', 'Runtime']
	for i, item in items {
		y := sidebar_item_y(i)
		if i == app.nav {
			app.box(8, y - 6, sidebar_w - 16, 38, 8, c_raised)
			app.fill(8, y - 6, 3, 38, c_accent)
			app.strong(pad + 8, y + 2, item, fs_body, c_text)
		} else {
			app.label(pad + 8, y + 2, item, fs_body, c_dim)
		}
	}

	app.label(pad + 8, h - footer_h - 52, '${app.store.count()} containers', fs_small, c_faint)
	app.label(pad + 8, h - footer_h - 32, 'wire 32 + 135 B', fs_small, c_faint)
}

fn sidebar_item_y(i int) int {
	return header_h + 30 + i * 44
}

fn (mut app App) click_sidebar(mx int, my int) bool {
	if mx >= sidebar_w || my <= header_h || my >= app.height() - footer_h {
		return false
	}
	items := ['Containers', 'Images', 'Volumes', 'Runtime']
	for i in 1 .. items.len {
		y := sidebar_item_y(i) - 6
		if my >= y && my <= y + 38 {
			app.nav = i
			app.note('${items[i].to_lower()} are not in the binary protocol yet')
			return true
		}
	}
	if my >= sidebar_item_y(0) - 6 && my <= sidebar_item_y(0) + 32 {
		app.nav = 0
		return true
	}
	return true
}
