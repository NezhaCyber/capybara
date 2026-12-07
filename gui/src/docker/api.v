module docker

import x.json2

pub struct Port {
pub:
	private_port int    @[json: PrivatePort]
	public_port  int    @[json: PublicPort]
	typ          string @[json: Type]
}

pub struct Container {
pub:
	id      string   @[json: Id]
	names   []string @[json: Names]
	image   string   @[json: Image]
	state   string   @[json: State]
	status  string   @[json: Status]
	created i64      @[json: Created]
	ports   []Port   @[json: Ports]
}

pub struct Sample {
pub:
	cpu_permil u16
	mem_kib    u64
	rx_kb      u64
	tx_kb      u64
}

struct CpuUsage {
	total u64 @[json: total_usage]
}

struct CpuStats {
	usage  CpuUsage @[json: cpu_usage]
	system u64      @[json: system_cpu_usage]
	online u32      @[json: online_cpus]
}

struct MemStats {
	usage u64 @[json: usage]
}

struct Net {
	rx u64 @[json: rx_bytes]
	tx u64 @[json: tx_bytes]
}

struct Stats {
	cpu      CpuStats       @[json: cpu_stats]
	precpu   CpuStats       @[json: precpu_stats]
	memory   MemStats       @[json: memory_stats]
	networks map[string]Net @[json: networks]
}

pub fn containers(socket_path string) ![]Container {
	body := get(socket_path, '/containers/json?all=1')!
	return json2.decode[[]Container](body)!
}

// sample asks for one stats frame. Docker answers with both the current and the
// previous CPU counters, so a single request is enough to compute a percentage.
pub fn sample(socket_path string, id string) !Sample {
	body := get(socket_path, '/containers/${id}/stats?stream=0')!
	st := json2.decode[Stats](body)!
	mut permil := u16(0)
	if st.cpu.usage.total > st.precpu.usage.total && st.cpu.system > st.precpu.system {
		cpu := f64(st.cpu.usage.total - st.precpu.usage.total)
		sys := f64(st.cpu.system - st.precpu.system)
		online := if st.cpu.online > 0 { f64(st.cpu.online) } else { 1.0 }
		permil = u16(cpu / sys * online * 100.0 * 10.0)
	}
	mut rx := u64(0)
	mut tx := u64(0)
	for _, n in st.networks {
		rx += n.rx
		tx += n.tx
	}
	return Sample{
		cpu_permil: permil
		mem_kib:    st.memory.usage / 1024
		rx_kb:      rx / 1024
		tx_kb:      tx / 1024
	}
}

pub fn containers_state(socket_path string, name string, action string) !string {
	return post(socket_path, '/containers/${name}/${action}')
}

pub struct Image {
pub:
	id      string   @[json: Id]
	tags    []string @[json: RepoTags]
	size    i64      @[json: Size]
	created i64      @[json: Created]
}

pub fn images(socket_path string) ![]Image {
	body := get(socket_path, '/images/json')!
	return json2.decode[[]Image](body)!
}

pub fn remove_container(socket_path string, name string) !string {
	return del(socket_path, '/containers/${name}?force=1')
}

pub fn remove_image(socket_path string, id string) !string {
	return del(socket_path, '/images/${id}?force=1')
}

fn del(socket_path string, path string) !string {
	return request(socket_path, 'DELETE', path)
}
