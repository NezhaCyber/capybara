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
	bg         gg.Color
	surface    gg.Color
	raised     gg.Color
	line       gg.Color
	text       gg.Color
	dim        gg.Color
	faint      gg.Color
	brand      gg.Color
	brand_soft gg.Color
	green      gg.Color
	amber      gg.Color
	red        gg.Color
	ok_soft    gg.Color
	warn_soft  gg.Color
	bad_soft   gg.Color
	sel        gg.Color
	white      gg.Color
}

pub const fs_10 = 10
pub const fs_11 = 11
pub const fs_12 = 12
pub const fs_13 = 13
pub const fs_14 = 14
pub const fs_16 = 16
pub const fs_20 = 20
pub const fs_22 = 22

pub const gap = 8
pub const pad = 20

fn dark_palette() Palette {
	return Palette{
		bg:         gg.rgb(10, 12, 16)
		surface:    gg.rgb(16, 19, 24)
		raised:     gg.rgb(24, 28, 35)
		line:       gg.rgb(32, 37, 46)
		text:       gg.rgb(235, 238, 243)
		dim:        gg.rgb(150, 158, 172)
		faint:      gg.rgb(104, 112, 128)
		brand:      gg.rgb(249, 115, 22)
		brand_soft: gg.rgb(58, 32, 14)
		green:      gg.rgb(52, 199, 123)
		amber:      gg.rgb(245, 158, 11)
		red:        gg.rgb(239, 90, 90)
		ok_soft:    gg.rgb(18, 45, 32)
		warn_soft:  gg.rgb(52, 36, 10)
		bad_soft:   gg.rgb(52, 22, 22)
		sel:        gg.rgb(26, 30, 38)
		white:      gg.rgb(255, 255, 255)
	}
}

fn light_palette() Palette {
	return Palette{
		bg:         gg.rgb(248, 249, 251)
		surface:    gg.rgb(255, 255, 255)
		raised:     gg.rgb(243, 245, 248)
		line:       gg.rgb(224, 227, 233)
		text:       gg.rgb(20, 23, 29)
		dim:        gg.rgb(95, 103, 117)
		faint:      gg.rgb(134, 142, 156)
		brand:      gg.rgb(234, 88, 12)
		brand_soft: gg.rgb(255, 237, 213)
		green:      gg.rgb(22, 163, 74)
		amber:      gg.rgb(180, 83, 9)
		red:        gg.rgb(220, 38, 38)
		ok_soft:    gg.rgb(220, 252, 231)
		warn_soft:  gg.rgb(254, 243, 199)
		bad_soft:   gg.rgb(254, 226, 226)
		sel:        gg.rgb(255, 240, 224)
		white:      gg.rgb(255, 255, 255)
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

// The system appearance is a LaunchServices default; reading it is one short
// process every few seconds, cheaper than an Objective-C bridge for a boolean.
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

fn (app &App) mono(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color: color
		size:  size
		mono:  true
	})
}

fn (app &App) right_mono(right int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(right, y, s, gg.TextCfg{
		color: color
		size:  size
		mono:  true
		align: .right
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

fn (app &App) frame(x int, y int, w int, h int, r f32, c gg.Color) {
	app.ctx.draw_rounded_rect_empty(f32(x), f32(y), f32(w), f32(h), r, c)
}

fn (app &App) hline(x int, y int, w int, c gg.Color) {
	app.ctx.draw_line(f32(x), f32(y), f32(x + w), f32(y), c)
}

fn (app &App) vline(x int, y int, h int, c gg.Color) {
	app.ctx.draw_line(f32(x), f32(y), f32(x), f32(y + h), c)
}

fn (app &App) dot(x int, y int, c gg.Color) {
	app.ctx.draw_circle_filled(f32(x), f32(y), 3.5, c)
}

// clip shortens a label to the pixels it is allowed to use.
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

fn (app &App) width_of(s string) int {
	return app.ctx.text_width(s)
}
