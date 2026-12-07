module ui

fn (mut app App) draw_sidebar(h int) {
	app.fill(0, topbar_h, sidebar_w, h - topbar_h - footer_h, app.pal.surface)
	app.vline(sidebar_w - 1, topbar_h, h - topbar_h - footer_h, app.pal.line)

	app.label(pad, nav_section_y(0), app.txt.sec_workspace, fs_10, app.pal.faint)
	app.nav_item(0, nav_item_y(0))
	app.label(pad, nav_section_y(1), app.txt.sec_resources, fs_10, app.pal.faint)
	app.nav_item(1, nav_item_y(1))
	app.nav_item(2, nav_item_y(2))
	app.label(pad, nav_section_y(2), app.txt.sec_system, fs_10, app.pal.faint)
	app.nav_item(3, nav_item_y(3))

	// bottom: mode toggles and the build credit
	theme := app.theme_rect(h)
	app.chip(theme.x, theme.y, theme.w, theme.h, app.pal.raised)
	app.label(theme.x + 10, theme.y + 6, '${app.txt.theme_word} ${app.txt.theme_name(app.mode)}',
		fs_11, app.pal.dim)

	lang := app.lang_rect(h)
	app.chip(lang.x, lang.y, lang.w, lang.h, app.pal.raised)
	app.label(lang.x + 10, lang.y + 6, app.txt.lang_toggle, fs_11, app.pal.dim)

	app.label(pad, h - footer_h - 34, 'capybara-gui ${app.version}', fs_10, app.pal.faint)
	app.label(pad, h - footer_h - 18, app.txt.powered, fs_10, app.pal.faint)
}

fn nav_section_y(group int) int {
	return match group {
		0 { topbar_h + 20 }
		1 { topbar_h + 20 + 18 + 34 + 18 }
		else { topbar_h + 20 + (18 + 34 * 3 + 18) + 18 }
	}
}

fn nav_item_y(i int) int {
	return match i {
		0 { topbar_h + 20 + 18 }
		1 { topbar_h + 20 + 18 + 34 + 18 + 18 }
		2 { topbar_h + 20 + 18 + 34 + 18 + 18 + 34 }
		else { topbar_h + 20 + (18 + 34 * 3 + 18) + 18 + 18 }
	}
}

fn (mut app App) nav_item(i int, y int) {
	item := app.txt.nav[i]
	if i == app.nav {
		app.box(pad - 6, y - 6, sidebar_w - 2 * (pad - 6), 34, 6, app.pal.raised)
		app.fill(pad - 6, y - 6, 3, 34, app.pal.brand)
		app.strong(pad + 6, y + 2, item, fs_13, app.pal.text)
	} else {
		app.label(pad + 6, y + 2, item, fs_13, app.pal.dim)
	}
}

fn (app &App) theme_rect(h int) Rect {
	label := '${app.txt.theme_word} ${app.txt.theme_name(app.mode)}'
	w := app.width_of(label) + 20
	if w > sidebar_w - 2 * pad {
		return Rect{
			x: pad
			y: h - footer_h - 96
			w: sidebar_w - 2 * pad
			h: 26
		}
	}
	return Rect{
		x: pad
		y: h - footer_h - 96
		w: w
		h: 26
	}
}

fn (app &App) lang_rect(h int) Rect {
	w := app.width_of(app.txt.lang_toggle) + 20
	return Rect{
		x: pad
		y: h - footer_h - 64
		w: w
		h: 26
	}
}

fn (mut app App) click_sidebar(mx int, my int) bool {
	if mx >= sidebar_w || my <= topbar_h || my >= app.height() - footer_h {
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
	for i in 0 .. 4 {
		top := nav_item_y(i) - 6
		if my >= top && my <= top + 34 {
			if i == app.nav {
				return true
			}
			app.nav = i
			app.note(app.txt.toast_not_wired(app.txt.nav[i]))
			return true
		}
	}
	return true
}
