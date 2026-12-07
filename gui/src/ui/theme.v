module ui

import gg
import os

pub enum ThemeMode {
	auto
	light
	dark
}

// shadcn/ui zinc tokens. One neutral ramp per appearance; the capybara orange
// is not part of the surface language any more.
pub struct Palette {
pub:
	bg           gg.Color
	fg           gg.Color
	card         gg.Color
	sidebar      gg.Color
	muted        gg.Color
	muted_fg     gg.Color
	border       gg.Color
	primary      gg.Color
	primary_fg   gg.Color
	destructive  gg.Color
	danger_fg    gg.Color
	hover        gg.Color
	selected     gg.Color
	header_bg    gg.Color
	table_head   gg.Color
	green        gg.Color
	green_bg     gg.Color
	green_border gg.Color
	amber        gg.Color
	amber_bg     gg.Color
	amber_border gg.Color
	red          gg.Color
	red_bg       gg.Color
	red_border   gg.Color
	overlay      gg.Color
	white        gg.Color
	brand        gg.Color
}

pub const fs_11 = 11
pub const fs_12 = 12
pub const fs_13 = 13
pub const fs_14 = 14
pub const fs_15 = 15
pub const fs_16 = 16
pub const fs_18 = 18
pub const fs_20 = 20
pub const fs_24 = 24

pub const pad = 24

fn dark_palette() Palette {
	return Palette{
		bg:           gg.rgb(9, 9, 11)
		fg:           gg.rgb(250, 250, 250)
		card:         gg.rgb(16, 16, 18)
		sidebar:      gg.rgb(12, 12, 14)
		muted:        gg.rgb(39, 39, 42)
		muted_fg:     gg.rgb(161, 161, 170)
		border:       gg.rgb(42, 42, 46)
		primary:      gg.rgb(250, 250, 250)
		primary_fg:   gg.rgb(24, 24, 27)
		destructive:  gg.rgb(153, 27, 27)
		danger_fg:    gg.rgb(254, 226, 226)
		hover:        gg.rgb(22, 22, 24)
		selected:     gg.rgb(31, 31, 35)
		header_bg:    gg.rgb(12, 12, 14)
		table_head:   gg.rgb(20, 20, 22)
		green:        gg.rgb(74, 222, 128)
		green_bg:     gg.rgb(5, 46, 22)
		green_border: gg.rgb(22, 101, 52)
		amber:        gg.rgb(251, 191, 36)
		amber_bg:     gg.rgb(42, 31, 10)
		amber_border: gg.rgb(120, 53, 15)
		red:          gg.rgb(248, 113, 113)
		red_bg:       gg.rgb(42, 15, 15)
		red_border:   gg.rgb(127, 29, 29)
		overlay:      gg.rgba(0, 0, 0, 200)
		white:        gg.rgb(255, 255, 255)
		brand:        gg.rgb(234, 88, 12)
	}
}

fn light_palette() Palette {
	return Palette{
		bg:           gg.rgb(237, 237, 239)
		fg:           gg.rgb(9, 9, 11)
		card:         gg.rgb(255, 255, 255)
		sidebar:      gg.rgb(250, 250, 250)
		muted:        gg.rgb(244, 244, 245)
		muted_fg:     gg.rgb(82, 82, 91)
		border:       gg.rgb(228, 228, 231)
		primary:      gg.rgb(24, 24, 27)
		primary_fg:   gg.rgb(250, 250, 250)
		destructive:  gg.rgb(220, 38, 38)
		danger_fg:    gg.rgb(250, 250, 250)
		hover:        gg.rgb(247, 247, 249)
		selected:     gg.rgb(241, 241, 243)
		header_bg:    gg.rgb(255, 255, 255)
		table_head:   gg.rgb(250, 250, 250)
		green:        gg.rgb(21, 128, 61)
		green_bg:     gg.rgb(240, 253, 244)
		green_border: gg.rgb(187, 247, 208)
		amber:        gg.rgb(180, 83, 9)
		amber_bg:     gg.rgb(255, 251, 235)
		amber_border: gg.rgb(253, 230, 138)
		red:          gg.rgb(185, 28, 28)
		red_bg:       gg.rgb(254, 242, 242)
		red_border:   gg.rgb(254, 202, 202)
		overlay:      gg.rgba(9, 9, 11, 180)
		white:        gg.rgb(255, 255, 255)
		brand:        gg.rgb(194, 65, 12)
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

// The system appearance is a LaunchServices default. It is read in-process
// through NSUserDefaults so the frame loop never waits on a child process.
fn system_prefers_dark() bool {
	$if macos {
		return system_prefers_dark_native()
	}
	return false
}

// cjk_font is the one single-file pan-Unicode font macOS ships. fontstash has
// no fallback chain, so Chinese is drawn from this face.
fn cjk_font() string {
	for p in ['/System/Library/Fonts/Supplemental/Arial Unicode.ttf', '/Library/Fonts/Arial Unicode.ttf'] {
		if os.is_file(p) {
			return p
		}
	}
	return ''
}

fn mono_font() string {
	for p in ['/System/Library/Fonts/SFNSMono.ttf', '/System/Library/Fonts/Supplemental/SFNSMono.ttf'] {
		if os.is_file(p) {
			return p
		}
	}
	return ''
}

fn (app &App) family() string {
	if app.lang == .zh {
		return app.cjk
	}
	return ''
}

// ---------------------------------------------------------------------------
// Text
//
// Inter is embedded in the binary as the normal face and SemiBold as the bold
// face, so `bold` is a real weight instead of a second draw at +1 px. Chinese
// switches the family to a CJK-capable system face; mono runs use SF Mono by
// path because the embedded family has no mono variant.
// ---------------------------------------------------------------------------

fn (app &App) label(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color:  color
		size:   size
		family: app.family()
	})
}

fn (app &App) strong(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color:  color
		size:   size
		bold:   true
		family: app.family()
	})
}

fn (app &App) mid(x int, cy int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, cy, s, gg.TextCfg{
		color:          color
		size:           size
		vertical_align: .middle
		family:         app.family()
	})
}

fn (app &App) mid_strong(x int, cy int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, cy, s, gg.TextCfg{
		color:          color
		size:           size
		bold:           true
		vertical_align: .middle
		family:         app.family()
	})
}

fn (app &App) right_mid(x int, cy int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, cy, s, gg.TextCfg{
		color:          color
		size:           size
		align:          .right
		vertical_align: .middle
		family:         app.family()
	})
}

fn (app &App) mono(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color:  color
		size:   size
		family: mono_font()
	})
}

fn (app &App) mono_mid(x int, cy int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, cy, s, gg.TextCfg{
		color:          color
		size:           size
		vertical_align: .middle
		family:         mono_font()
	})
}

fn (app &App) mono_right(x int, y int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, y, s, gg.TextCfg{
		color:  color
		size:   size
		align:  .right
		family: mono_font()
	})
}

fn (app &App) mono_right_mid(x int, cy int, s string, size int, color gg.Color) {
	app.ctx.draw_text(x, cy, s, gg.TextCfg{
		color:          color
		size:           size
		align:          .right
		vertical_align: .middle
		family:         mono_font()
	})
}

fn (app &App) text_w(s string, size int) int {
	app.ctx.set_text_cfg(gg.TextCfg{
		size:   size
		family: app.family()
	})
	return app.ctx.text_width(s)
}

fn (app &App) text_w_bold(s string, size int) int {
	app.ctx.set_text_cfg(gg.TextCfg{
		size:   size
		bold:   true
		family: app.family()
	})
	return app.ctx.text_width(s)
}

fn (app &App) mono_w(s string, size int) int {
	app.ctx.set_text_cfg(gg.TextCfg{
		size:   size
		family: mono_font()
	})
	return app.ctx.text_width(s)
}

fn (app &App) clip(s string, pixels int, size int) string {
	if app.text_w(s, size) <= pixels {
		return s
	}
	mut out := s
	mut guard := 0
	for out.len > 1 && app.text_w(out + '…', size) > pixels && guard < 200 {
		out = out[..out.len - 1]
		guard++
	}
	return out + '…'
}

fn (app &App) wrap(s string, max_w int, size int) []string {
	mut lines := []string{}
	mut line := ''
	mut last_space := -1
	for r in s.runes() {
		c := r.str()
		cand := line + c
		if app.text_w(cand, size) > max_w && line != '' {
			if last_space >= 0 {
				lines << line[..last_space]
				line = line[last_space + 1..] + c
				last_space = -1
			} else {
				lines << line
				line = c
			}
		} else {
			line = cand
			if r == ` ` {
				last_space = line.len - 1
			}
		}
	}
	if line != '' {
		lines << line
	}
	return lines
}

fn (app &App) paragraph(x int, y int, s string, max_w int, size int, color gg.Color, line_h int) int {
	mut cy := y
	for line in app.wrap(s, max_w, size) {
		app.label(x, cy, line, size, color)
		cy += line_h
	}
	return cy - y
}

// ---------------------------------------------------------------------------
// Shapes
// ---------------------------------------------------------------------------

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

fn (app &App) dot(x int, y int, r f32, c gg.Color) {
	app.ctx.draw_circle_filled(f32(x), f32(y), r, c)
}
