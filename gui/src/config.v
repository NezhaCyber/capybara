import os

const app_version = '0.1.0'
const min_poll_ms = 50

struct Config {
pub mut:
	control_path string
	docker_path  string
	poll_ms      int = 1000
	mock         bool
	headless     bool
	once         bool
	theme        string = 'auto'
	lang         string
}

fn config_from_env() Config {
	mut cfg := Config{}
	home := os.getenv('HOME')
	cfg.control_path = '${home}/.capybara/control.sock'
	cfg.docker_path = '${home}/.capybara/docker.sock'
	if v := os.getenv_opt('CAPYBARA_CONTROL') {
		cfg.control_path = v
	}
	if v := os.getenv_opt('CAPYBARA_DOCKER') {
		cfg.docker_path = v
	}
	if v := os.getenv_opt('CAPYBARA_POLL_MS') {
		ms := v.int()
		if ms >= min_poll_ms {
			cfg.poll_ms = ms
		}
	}
	if os.getenv('CAPYBARA_MOCK') == '1' {
		cfg.mock = true
	}
	return cfg
}

fn parse_args() !Config {
	mut cfg := config_from_env()
	mut i := 1
	for i < os.args.len {
		arg := os.args[i]
		match arg {
			'--mock' {
				cfg.mock = true
			}
			'--theme' {
				i++
				if i >= os.args.len {
					return error('--theme needs auto, light or dark')
				}
				cfg.theme = os.args[i]
			}
			'--lang' {
				i++
				if i >= os.args.len {
					return error('--lang needs en or zh')
				}
				cfg.lang = os.args[i]
			}
			'--headless' {
				cfg.headless = true
			}
			'--once' {
				cfg.headless = true
				cfg.once = true
			}
			'--control' {
				i++
				if i >= os.args.len {
					return error('--control needs a path')
				}
				cfg.control_path = os.args[i]
			}
			'--docker' {
				i++
				if i >= os.args.len {
					return error('--docker needs a path')
				}
				cfg.docker_path = os.args[i]
			}
			'--poll' {
				i++
				if i >= os.args.len {
					return error('--poll needs a value in milliseconds')
				}
				ms := os.args[i].int()
				if ms == 0 {
					return error('--poll wants a number')
				}
				if ms < min_poll_ms {
					return error('--poll must be at least ${min_poll_ms}')
				}
				cfg.poll_ms = ms
			}
			'--help', '-h' {
				print_help()
				exit(0)
			}
			else {
				return error('unknown option ${arg}, try --help')
			}
		}

		i++
	}
	return cfg
}

fn print_help() {
	println('capybara-gui ${app_version} -- client for the capybara container runtime')
	println('')
	println('usage: capybara-gui [options]')
	println('')
	println('  (no options)     open the window')
	println('  --theme  MODE    auto, light or dark (default auto, follows the system)')
	println('  --lang   LANG    en or zh (default: the device language)')
	println('  --mock           use generated data instead of a socket')
	println('  --headless       print the report instead of opening a window')
	println('  --once           print one report and exit')
	println('  --control PATH   capybara control socket (default ~/.capybara/control.sock)')
	println('  --docker  PATH   docker socket inside capybara (default ~/.capybara/docker.sock)')
	println('  --poll MS        refresh interval, ${min_poll_ms} or more (default 1000)')
	println('  --help           this text')
	println('')
	println('env: CAPYBARA_CONTROL, CAPYBARA_DOCKER, CAPYBARA_POLL_MS, CAPYBARA_MOCK=1')
}
