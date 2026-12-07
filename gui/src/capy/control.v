module capy

import net.unix
import time

// capybara's control plane: one uppercase verb per connection, `key=value`
// lines back. This is the same socket the CLI uses, so the window sees exactly
// what `capybara stat` prints.
pub fn stat(socket_path string) !map[string]string {
	mut conn := unix.connect_stream(socket_path)!
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(2 * time.second)
	conn.write_string('STAT\n')!

	mut out := []u8{}
	mut buf := []u8{len: 4096}
	for {
		n := conn.read(mut buf) or { break }
		if n <= 0 {
			break
		}
		out << buf[..n]
	}

	mut fields := map[string]string{}
	for line in out.bytestr().split_into_lines() {
		if line.len == 0 {
			continue
		}
		eq := line.index('=') or { continue }
		fields[line[..eq]] = line[eq + 1..]
	}
	return fields
}

pub fn running(socket_path string) bool {
	stat(socket_path) or { return false }
	return true
}
