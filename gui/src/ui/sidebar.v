module ui

fn sidebar_item_y(i int) int {
	return header_h + 30 + i * 44
}

fn (mut app App) draw_sidebar(h int) {
	app.fill(0, header_h, sidebar_w, h - header_h - footer_h, app.pal.panel)
	app.ctx.draw_line(f32(sidebar_w) - 1, f32(header_h), f32(sidebar_w) - 1, f32(h - footer_h),
		app.pal.line)

	for i, item in app.txt.nav {
		y := sidebar_item_y(i)
		if i == app.nav {
			app.box(8, y - 6, sidebar_w - 16, 38, 8, app.pal.raised)
			app.fill(8, y - 6, 3, 38, app.pal.accent)
			app.strong(pad + 8, y + 2, item, fs_body, app.pal.text)
		} else {
			app.label(pad + 8, y + 2, item, fs_body, app.pal.dim)
		}
	}

	app.label(pad + 8, h - footer_h - 112, app.txt.wire_word + ' 32 + 135 B', fs_small,
		app.pal.faint)

	theme := app.theme_rect(h)
	app.box(theme.x, theme.y, theme.w, theme.h, 8, app.pal.raised)
	app.label(theme.x + 11, theme.y + 6, '${app.txt.theme_word} ${app.txt.theme_name(app.mode)}',
		fs_small, app.pal.dim)

	lang := app.lang_rect(h)
	app.box(lang.x, lang.y, lang.w, lang.h, 8, app.pal.raised)
	app.label(lang.x + 11, lang.y + 6, app.txt.lang_toggle, fs_small, app.pal.dim)
}

fn (app &App) theme_rect(h int) Rect {
	label := '${app.txt.theme_word} ${app.txt.theme_name(app.mode)}'
	w := app.ctx.text_width(label) + 22
	if w > sidebar_w - 2 * pad {
		return Rect{
			x: pad
			y: h - footer_h - 76
			w: sidebar_w - 2 * pad
			h: 28
		}
	}
	return Rect{
		x: pad
		y: h - footer_h - 76
		w: w
		h: 28
	}
}

fn (app &App) lang_rect(h int) Rect {
	w := app.ctx.text_width(app.txt.lang_toggle) + 22
	return Rect{
		x: pad
		y: h - footer_h - 42
		w: w
		h: 28
	}
}

fn (mut app App) click_sidebar(mx int, my int) bool {
	if mx >= sidebar_w || my <= header_h || my >= app.height() - footer_h {
		return false
	}
	h := app.height()
	theme := app.theme_rect(h)
	if mx >= theme.x && mx <= theme.x + theme.w && my >= theme.y && my <= theme.y + theme.h {
		app.cycle_theme()
		return true
	}
	lang := app.lang_rect(h)
	if mx >= lang.x && mx <= lang.x + lang.w && my >= lang.y && my <= lang.y + lang.h {
		app.toggle_lang()
		return true
	}
	for i, item in app.txt.nav {
		if i == app.nav {
			continue
		}
		y := sidebar_item_y(i) - 6
		if my >= y && my <= y + 38 {
			app.nav = i
			app.note(app.txt.toast_not_wired(item))
			return true
		}
	}
	if my >= sidebar_item_y(0) - 6 && my <= sidebar_item_y(0) + 32 {
		app.nav = 0
		return true
	}
	return true
}
