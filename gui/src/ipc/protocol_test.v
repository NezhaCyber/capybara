module ipc

fn test_wire_sizes_match_the_assembly_side() {
	assert info_size == 135
	assert header_size == 32
	assert command_size == 36
	assert reply_size == 8
}

fn test_command_name_is_bounded_and_terminated() {
	cmd := make_command(.start_app, 'api-srv')
	assert cmd.op == 2
	assert cstr(cmd.name[..]) == 'api-srv'
	long := make_command(.stop_app, 'x'.repeat(64))
	assert cstr(long.name[..]).len == 31
}

fn test_engine_byte_decodes() {
	assert engine_from_byte(0) == .down
	assert engine_from_byte(1) == .up
	assert engine_from_byte(2) == .starting
	assert engine_from_byte(9) == .down
}

fn test_container_labels() {
	mut c := ContainerInfo{}
	assert c.state_label() == 'stopped'
	assert c.port_label() == '-'
	c.state = 1
	c.host_port = 8080
	c.guest_port = 80
	assert c.state_label() == 'running'
	assert c.port_label() == '8080:80'
	c.cpu_permil = 125
	assert c.cpu_percent() == 12.5
	c.mem_kib = 2048
	assert c.mem_mib() == 2.0
}

fn test_put_fixed_writes_the_field_and_zeroes_the_tail() {
	mut field := [16]u8{}
	put_fixed(&field[0], field.len, 'api-srv')
	assert cstr(field[..]) == 'api-srv'
	put_fixed(&field[0], field.len, 'x')
	assert cstr(field[..]) == 'x'
	assert field[2] == 0
}

fn test_put_fixed_stops_at_the_field_size() {
	mut field := [8]u8{}
	put_fixed(&field[0], field.len, 'longer-than-eight')
	assert cstr(field[..]) == 'longer-t'
}
