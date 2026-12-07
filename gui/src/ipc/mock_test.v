module ipc

// The mock backend must model removals, not just report fixtures, so the
// delete flows in the window can be exercised without a daemon.
fn test_mock_removes_containers_and_images() ! {
	mut m := new_mock()
	assert m.stats()!.count == 3

	m.remove_container('api-srv')!
	page := m.stats()!
	assert page.count == 2
	assert page.items[0].name_str() == 'pg'
	assert page.items[1].name_str() == 'worker'

	imgs := m.images()!
	assert imgs.len == 3
	m.remove_image(imgs[0].id)!
	left := m.images()!
	assert left.len == 2
	assert left[0].id != imgs[0].id
}

fn test_mock_remove_missing_is_an_error() {
	mut m := new_mock()
	m.remove_container('does-not-exist') or { return }
	assert false
}

fn test_mock_remove_missing_image_is_an_error() {
	mut m := new_mock()
	m.remove_image('sha256:ffff') or { return }
	assert false
}
