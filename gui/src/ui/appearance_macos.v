module ui

import macos

// Adopt the window's native chrome to the theme. Without this a dark content
// area keeps a light titlebar when the system is in light mode.
fn sync_window_appearance(dark bool) {
	nsapp := macos.msg_id(macos.get_class('NSApplication'), 'sharedApplication')
	mut win := macos.msg_id(nsapp, 'mainWindow')
	if win == 0 {
		windows := macos.msg_id(nsapp, 'windows')
		if windows != 0 {
			win = macos.msg_id_u64(windows, 'objectAtIndex:', 0)
		}
	}
	if win == 0 {
		return
	}
	name := if dark { 'NSAppearanceNameDarkAqua' } else { 'NSAppearanceNameAqua' }
	appearance := macos.msg_id1(macos.get_class('NSAppearance'), 'appearanceNamed:',
		macos.nsstring(name))
	if appearance == 0 {
		return
	}
	macos.msg_void1(win, 'setAppearance:', appearance)
	macos.msg_void1(nsapp, 'setAppearance:', appearance)
}

// system_prefers_dark_native reads AppleInterfaceStyle in-process. The old
// `defaults read` approach spawned a process on the UI thread every few
// seconds, which showed up as a periodic hitch.
fn system_prefers_dark_native() bool {
	defaults := macos.msg_id(macos.get_class('NSUserDefaults'), 'standardUserDefaults')
	key := macos.nsstring('AppleInterfaceStyle')
	val := macos.msg_id1(defaults, 'stringForKey:', key)
	if val == 0 {
		return false
	}
	// AppleInterfaceStyle only exists while the system is dark.
	return val != 0
}
