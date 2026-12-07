module ui

import ipc
import time

struct ImageColumns {
pub:
	repo    int
	id      int
	size    int
	created int
}

fn (app &App) image_columns(card Rect) ImageColumns {
	return ImageColumns{
		repo:    card.x + 20
		id:      card.x + 300
		size:    card.x + card.w - 20 - 150
		created: card.x + card.w - 20
	}
}

fn image_title(img ipc.ImageInfo) string {
	if img.tags.len > 0 {
		return img.tags[0]
	}
	return '<none>'
}

fn image_short_id(id string) string {
	base := if id.starts_with('sha256:') { id[7..] } else { id }
	return if base.len > 12 { base[..12] } else { base }
}

fn human_size(bytes i64) string {
	mb := f64(bytes) / (1024.0 * 1024.0)
	if mb >= 1024.0 {
		return '${mb / 1024.0:.1f} GB'
	}
	if mb >= 10.0 {
		return '${mb:.0f} MB'
	}
	return '${mb:.1f} MB'
}

fn age_label(created i64) string {
	secs := time.now().unix() - created
	if secs < 0 {
		return 'just now'
	}
	if secs < 60 {
		return '${secs}s ago'
	}
	if secs < 3600 {
		return '${secs / 60}m ago'
	}
	if secs < 86400 {
		return '${secs / 3600}h ago'
	}
	return '${secs / 86400}d ago'
}

fn (mut app App) draw_images(card Rect) {
	app.draw_table_head_bg(card)
	cols := app.image_columns(card)
	head_cy := card.y + card_head_h / 2
	app.mid_strong(cols.repo, head_cy, app.txt.image_cols[0], fs_12, app.pal.muted_fg)
	app.mid_strong(cols.id, head_cy, app.txt.image_cols[1], fs_12, app.pal.muted_fg)
	app.right_mid(cols.size, head_cy, app.txt.image_cols[2], fs_12, app.pal.muted_fg)
	app.right_mid(cols.created, head_cy, app.txt.image_cols[3], fs_12, app.pal.muted_fg)

	if app.images.len == 0 {
		if app.images_err != '' {
			app.empty_card(card, app.txt.images_unavailable, app.clip(app.images_err, card.w - 96,
				fs_13))
		} else {
			app.empty_card(card, app.txt.images_empty_title, app.txt.images_empty_detail)
		}
		return
	}
	base := app.table_top(card)
	for i in 0 .. app.visible_rows() {
		idx := app.img_scroll + i
		if idx >= app.images.len {
			break
		}
		img := app.images[idx]
		row_y := base + i * row_h
		if idx == app.image_sel {
			app.fill(card.x + 1, row_y, card.w - 2, row_h, app.pal.selected)
		} else if idx == app.hover {
			app.fill(card.x + 1, row_y, card.w - 2, row_h, app.pal.hover)
		}
		app.draw_image_row(card, img, row_y)
		app.hline(card.x + 20, row_y + row_h - 1, card.w - 40, app.pal.border)
	}
	app.draw_scrollbar(card, app.images.len, app.img_scroll)
	left := '${app.txt.images_summary(app.images.len)} · ${total_image_size(app.images)}'
	app.draw_card_footer(card, left, app.txt.updated_label(seconds_since(app.images_at)))
}

fn (mut app App) draw_image_row(card Rect, img ipc.ImageInfo, y int) {
	cols := app.image_columns(card)
	cy := y + row_h / 2
	tag := image_title(img)
	color := if img.tags.len > 0 { app.pal.fg } else { app.pal.muted_fg }
	app.mid_strong(cols.repo, cy, app.clip(tag, 250, fs_14), fs_14, color)
	app.mono_mid(cols.id, cy, image_short_id(img.id), fs_12, app.pal.muted_fg)
	app.mono_right_mid(cols.size, cy, human_size(img.size), fs_13, app.pal.fg)
	app.right_mid(cols.created, cy, age_label(img.created), fs_13, app.pal.muted_fg)
}
