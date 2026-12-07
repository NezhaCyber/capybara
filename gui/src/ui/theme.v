module ui

import gg
import os

pub enum ThemeMode {
	auto
	light
	dark
}

pub struct Palette {
pub:
	bg     gg.Color
	panel  gg.Color
	raised gg.Color
	line   gg.Color
	text   gg.Color
	dim    gg.Color
	faint  gg.Color
	accent gg.Color
	green  gg.Color
	amber  gg.Color
	red    gg.Color
	sel    gg.Color
}

pub const pad = 16
pub const radius = 8
pub const fs_body = 14
pub const fs_small = 12
pub const fs_title = 19

fn dark_palette() Palette {
	return Palette{
		bg:     gg.rgb(15, 17, 21)
		panel:  gg.rgb(21, 24, 30)
		raised: gg.rgb(28, 32, 40)
		line:   gg.rgb(37, 42, 51)
		text:   gg.rgb(230, 233, 239)
		dim:    gg.rgb(139, 147, 163)
		faint:  gg.rgb(92, 100, 115)
		accent: gg.rgb(76, 141, 255)
		green:  gg.rgb(61, 196, 122)
		amber:  gg.rgb(242, 184, 75)
		red:    gg.rgb(240, 90, 90)
		sel:    gg.rgb(36, 44, 60)
	}
}

fn light_palette() Palette {
	return Palette{
		bg:     gg.rgb(246, 247, 250)
		panel:  gg.rgb(255, 255, 255)
		raised: gg.rgb(236, 239, 244)
		line:   gg.rgb(214, 220, 230)
		text:   gg.rgb(26, 29, 36)
		dim:    gg.rgb(92, 102, 117)
		faint:  gg.rgb(132, 142, 158)
		accent: gg.rgb(47, 111, 237)
		green:  gg.rgb(28, 150, 92)
		amber:  gg.rgb(176, 120, 0)
		red:    gg.rgb(200, 60, 60)
		sel:    gg.rgb(226, 236, 255)
	}
}

fn palette_for(mode ThemeMode, system_dark bool) Palette {
	dark := match mode {
		.dark { true }
		.light { false }
		.auto { system_dark }
	}
	return if dark { dark_palette() } else { light_palette() }
}

// The system appearance is a LaunchServices default, and reading it is one
// short-lived process every few seconds -- cheaper to live with than an
// Objective-C bridge for a single boolean.
fn system_prefers_dark() bool {
	$if macos {
		r := os.exec(['defaults', 'read', '-g', 'AppleInterfaceStyle'])
		return r.exit_code == 0 && r.output.trim_space() == 'Dark'
	}
	return false
}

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
