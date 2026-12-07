module ui

import gg

// The mark from gui/assets/logo.png, drawn with the same geometry so the app
// icon and the header tile cannot drift apart. Sizes under 24 px lose the
// nostrils first; that is fine, the silhouette carries it.
fn (app &App) draw_logo(x int, y int, size int) {
	s := f32(size)
	brand := app.pal.brand
	app.ctx.draw_rounded_rect_filled(f32(x), f32(y), s, s, s * 0.23, brand)

	hx := f32(x) + s * 0.17
	hy := f32(y) + s * 0.36
	hw := s * 0.66
	hh := s * 0.44

	// ears first, only the top clears the head
	app.ctx.draw_circle_filled(hx + hw * 0.12, hy - hh * 0.03, s * 0.075, app.pal.white)
	app.ctx.draw_circle_filled(hx + hw * 0.88, hy - hh * 0.03, s * 0.075, app.pal.white)

	app.ctx.draw_rounded_rect_filled(hx, hy, hw, hh, hw * 0.24, app.pal.white)

	sn_y := hy + hh * 0.46
	app.ctx.draw_rounded_rect_filled(hx + hw * 0.18, sn_y, hw * 0.64, hh * 0.5, hw * 0.2, gg.rgb(255,
		247, 237))

	app.ctx.draw_circle_filled(hx + hw * 0.28, hy + hh * 0.26, s * 0.022, brand)
	app.ctx.draw_circle_filled(hx + hw * 0.72, hy + hh * 0.26, s * 0.022, brand)
	if size >= 24 {
		app.ctx.draw_circle_filled(hx + hw * 0.42, sn_y + hh * 0.2, s * 0.013, brand)
		app.ctx.draw_circle_filled(hx + hw * 0.58, sn_y + hh * 0.2, s * 0.013, brand)
	}
}
