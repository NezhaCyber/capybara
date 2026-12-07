module ipc

import net.unix
import time

// A poll is a fixed number of bytes: header, then count * info_size. The
// buffers are allocated once in new_client, so stats() does not touch the
// allocator after startup.
pub struct Client {
pub mut:
	path  string
	open  bool
	conn  &unix.StreamConn = unsafe { nil }
	hdr   []u8
	in    []u8
	out   []u8
	reply []u8
}

pub fn new_client(path string) Client {
	return Client{
		path:  path
		open:  false
		conn:  unsafe { nil }
		hdr:   []u8{len: header_size}
		in:    []u8{len: max_containers * info_size}
		out:   []u8{len: command_size}
		reply: []u8{len: reply_size}
	}
}

pub fn (mut c Client) connect() ! {
	if c.open {
		return
	}
	mut conn := unix.connect_stream(c.path)!
	conn.set_read_timeout(3 * time.second)
	c.conn = conn
	c.open = true
}

pub fn (mut c Client) close() {
	if !c.open {
		return
	}
	c.conn.close() or {}
	c.open = false
	c.conn = unsafe { nil }
}

pub fn (mut c Client) stats() !StatsPage {
	if !c.open {
		return error('not connected')
	}
	c.write_command(make_command(.get_stats, ''))!
	c.read_into(mut c.hdr[..])!

	magic := le_u32(c.hdr, 0)
	if magic != wire_magic {
		return error('not a capybara socket (magic ${magic:x})')
	}
	version := le_u16(c.hdr, 4)
	if version != wire_version {
		return error('protocol version ${version}, this client speaks ${wire_version}')
	}
	count := int(le_u16(c.hdr, 6))
	if count > max_containers {
		return error('${count} containers, the wire caps at ${max_containers}')
	}

	mut page := StatsPage{}
	page.count = count
	page.engine = engine_from_byte(c.hdr[8])
	page.cpu_permil = le_u16(c.hdr, 12)
	page.mem_kib = le_u64(c.hdr, 16)
	page.uptime_sec = le_u64(c.hdr, 24)
	if count == 0 {
		return page
	}

	c.read_into(mut c.in[0..count * info_size])!
	for i in 0 .. count {
		raw := unsafe { c.in[i * info_size..(i + 1) * info_size] }
		unsafe { vmemcpy(&page.items[i], raw.data, info_size) }
	}
	return page
}

pub fn (mut c Client) images() ![]ImageInfo {
	return error('capybara-gui: image listing needs the live backend')
}

pub fn (mut c Client) remove_container(name string) ! {
	return error('capybara-gui: delete needs the live backend')
}

pub fn (mut c Client) remove_image(id string) ! {
	return error('capybara-gui: delete needs the live backend')
}

pub fn (mut c Client) command(op OpCode, name string) ! {
	if !c.open {
		return error('not connected')
	}
	c.write_command(make_command(op, name))!
	c.read_into(mut c.reply[..])!
	if c.reply[0] != reply_ok {
		return error('${op} ${name} rejected (code ${c.reply[0]})')
	}
}

fn (mut c Client) write_command(cmd Command) ! {
	unsafe { vmemcpy(c.out.data, &cmd, command_size) }
	c.conn.write(c.out)!
}

fn (mut c Client) read_into(mut buf []u8) ! {
	mut off := 0
	for off < buf.len {
		mut chunk := unsafe { buf[off..] } // view, not a copy: the bytes land in buf
		n := c.conn.read(mut chunk)!
		if n == 0 {
			c.open = false
			return error('connection closed by the daemon')
		}
		off += n
	}
}
