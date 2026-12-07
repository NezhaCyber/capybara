module docker

import net.unix
import time

// The Docker Engine API over the Unix socket capybara already proxies. HTTP/1.0
// keeps the reply simple: the daemon closes the connection when the body is
// done, so there is no chunked framing to parse.
fn request(socket_path string, method string, path string) !string {
	mut conn := unix.connect_stream(socket_path)!
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(2 * time.second)
	req := '${method} ${path} HTTP/1.0\r\nHost: docker\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'
	conn.write_string(req)!

	mut out := []u8{}
	mut buf := []u8{len: 65536}
	for {
		n := conn.read(mut buf) or { break }
		if n <= 0 {
			break
		}
		out << buf[..n]
	}

	resp := out.bytestr()
	split := resp.index('\r\n\r\n') or { return error('docker: malformed http reply') }
	head := resp[..split]
	body := resp[split + 4..]

	line := head.split_into_lines()[0]
	parts := line.split(' ')
	if parts.len < 2 {
		return error('docker: malformed status line')
	}
	code := parts[1].int()
	if code < 200 || code >= 300 {
		detail := body.trim_space()
		return error('docker: http ${code}${if detail.len > 0 { ': ' + detail } else { '' }}')
	}
	return body
}

fn get(socket_path string, path string) !string {
	return request(socket_path, 'GET', path)
}

fn post(socket_path string, path string) !string {
	return request(socket_path, 'POST', path)
}
