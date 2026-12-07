module ui

import time

fn (app &App) nav_item_top(i int) int {
	return match i {
		0 { 124 }
		1 { 212 }
		2 { 254 }
		else { 342 }
	}
}

fn (app &App) nav_section_top(group int) int {
	return match group {
		0 { 104 }
		1 { 192 }
		else { 322 }
	}
}

fn (app &App) nav_rect(i int) Rect {
	return Rect{
		x: 12
		y: app.nav_item_top(i)
		w: sidebar_w - 24
		h: 40
	}
}

fn (mut app App) draw_sidebar(h int) {
	app.fill(0, 0, sidebar_w, h - footer_h, app.pal.sidebar)
	app.vline(sidebar_w - 1, 0, h - footer_h, app.pal.border)

	// brand mark and wordmark
	app.box(20, 20, 30, 30, 7, app.pal.brand)
	mark_w := app.text_w_bold('C', fs_16)
	app.mid_strong(20 + (30 - mark_w) / 2, 35, 'C', fs_16, app.pal.white)
	app.strong(60, 22, 'Capybara', fs_18, app.pal.fg)
	app.right_mid(sidebar_w - 20, 35, 'v${app.version}', fs_12, app.pal.muted_fg)
	app.label(60, 48, app.txt.tagline, fs_12, app.pal.muted_fg)
	app.hline(0, 84, sidebar_w - 1, app.pal.border)

	app.strong(20, app.nav_section_top(0), app.txt.sec_workspace, fs_12, app.pal.muted_fg)
	app.nav_item(0)

	app.strong(20, app.nav_section_top(1), app.txt.sec_resources, fs_12, app.pal.muted_fg)
	app.nav_item(1)
	app.nav_item(2)

	app.strong(20, app.nav_section_top(2), app.txt.sec_system, fs_12, app.pal.muted_fg)
	app.nav_item(3)

	app.hline(0, h - footer_h - 132, sidebar_w - 1, app.pal.border)
	row_cy := h - footer_h - 96
	theme := '${app.txt.theme_word} · ${app.txt.theme_name(app.mode)}'
	app.mid(20, row_cy, theme, fs_12, app.pal.muted_fg)
	app.mid_strong(sidebar_w - 20, row_cy, app.txt.lang_toggle, fs_12, app.pal.fg)
}

fn (mut app App) nav_item(i int) {
	r := app.nav_rect(i)
	selected := i == app.nav
	color := if selected { app.pal.fg } else { app.pal.muted_fg }
	if selected {
		app.box(r.x, r.y, r.w, r.h, 8, app.pal.muted)
		app.mid_strong(r.x + 16, r.y + r.h / 2, app.txt.nav[i], fs_14, color)
	} else {
		if i == app.side_hover {
			app.box(r.x, r.y, r.w, r.h, 8, app.pal.hover)
		}
		app.mid(r.x + 16, r.y + r.h / 2, app.txt.nav[i], fs_14, color)
	}
	if i == 0 {
		app.count_badge(r, '${app.store.count()}', selected)
	} else if i == 1 && app.images.len > 0 {
		app.count_badge(r, '${app.images.len}', selected)
	}
}

fn (mut app App) count_badge(r Rect, n string, active bool) {
	w := if app.text_w_bold(n, fs_12) + 14 < 24 { 24 } else { app.text_w_bold(n, fs_12) + 14 }
	bg := app.pal.card
	x := r.x + r.w - 12 - w
	y := r.y + 9
	app.box(x, y, w, 22, 11, bg)
	app.frame(x, y, w, 22, 11, app.pal.border)
	app.mid_strong(x + w / 2, y + 11, n, fs_12, app.pal.muted_fg)
	_ = active
}

fn (app &App) sidebar_hover_at(mx int, my int) int {
	for i in 0 .. 4 {
		r := app.nav_rect(i)
		if mx >= r.x && mx <= r.x + r.w && my >= r.y && my <= r.y + r.h {
			return i
		}
	}
	return -1
}

fn (app &App) theme_rect(h int) Rect {
	label := '${app.txt.theme_word} · ${app.txt.theme_name(app.mode)}'
	return Rect{
		x: 12
		y: h - footer_h - 112
		w: app.text_w(label, fs_12) + 16
		h: 32
	}
}

fn (app &App) lang_rect(h int) Rect {
	w := app.text_w_bold(app.txt.lang_toggle, fs_12) + 16
	return Rect{
		x: sidebar_w - 16 - w
		y: h - footer_h - 112
		w: w
		h: 32
	}
}

fn (mut app App) click_sidebar(mx int, my int) bool {
	if mx >= sidebar_w || my >= app.height() - footer_h {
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
		r := app.nav_rect(i)
		if my >= r.y && my <= r.y + r.h && mx >= r.x && mx <= r.x + r.w {
			if i == 0 {
				app.nav = 0
				app.drawer_open = false
				app.hover = app.store.selected
				return true
			}
			if i == 1 {
				app.nav = 1
				app.drawer_open = false
				app.images_at = time.unix(0)
				app.hover = app.image_sel
				return true
			}
			app.note(app.txt.toast_not_wired(app.txt.nav[i]))
			return true
		}
	}
	return true
}
