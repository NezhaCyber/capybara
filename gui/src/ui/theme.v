module ui

import gg

// One palette, one scale. Everything the window draws comes from here so the
// views stay layout-only.
pub const c_bg = gg.rgb(15, 17, 21)
pub const c_panel = gg.rgb(21, 24, 30)
pub const c_raised = gg.rgb(28, 32, 40)
pub const c_line = gg.rgb(37, 42, 51)
pub const c_text = gg.rgb(230, 233, 239)
pub const c_dim = gg.rgb(139, 147, 163)
pub const c_faint = gg.rgb(92, 100, 115)
pub const c_accent = gg.rgb(76, 141, 255)
pub const c_green = gg.rgb(61, 196, 122)
pub const c_amber = gg.rgb(242, 184, 75)
pub const c_red = gg.rgb(240, 90, 90)

pub const pad = 16
pub const radius = 8
pub const fs_body = 14
pub const fs_small = 12
pub const fs_title = 19

fn (app &App) label(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color: color
		size:  size
	})
}

fn (app &App) strong(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color: color
		size:  size
		bold:  true
	})
}

fn (app &App) right_label(right int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(right, y, s, gg.TextCfg{
		color: color
		size:  size
		align: .right
	})
}

fn (app &App) fill(x int, y int, w int, h int, c gg.Color) {
	app.ctx.draw_rect_filled(f32(x), f32(y), f32(w), f32(h), c)
}

fn (app &App) box(x int, y int, w int, h int, r f32, c gg.Color) {
	app.ctx.draw_rounded_rect_filled(f32(x), f32(y), f32(w), f32(h), r, c)
}

fn (app &App) hline(x int, y int, w int, c gg.Color) {
	app.ctx.draw_line(f32(x), f32(y), f32(x + w), f32(y), c)
}

fn (app &App) dot(x int, y int, c gg.Color) {
	app.ctx.draw_circle_filled(f32(x), f32(y), 4, c)
}

// clip shortens a label to what fits a column, so long container names do not
// bleed into the next column.
fn (app &App) clip(s string, pixels int) string {
	if app.ctx.text_width(s) <= pixels {
		return s
	}
	mut out := s
	mut guard := 0
	for out.len > 1 && app.ctx.text_width(out + '…') > pixels && guard < 200 {
		out = out[..out.len - 1]
		guard++
	}
	return out + '…'
}
