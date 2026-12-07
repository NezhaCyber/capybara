module ui

import ipc
import os

pub enum Lang {
	en
	zh
}

// One struct per language, chosen once at startup (or by the sidebar toggle).
// Views ask it for words, never for a language code.
pub struct Text {
pub mut:
	zh               bool
	tagline          string
	nav              []string
	tabs             []string
	containers_title string
	btn              []string
	cols             []string
	no_containers    string
	select_hint      string
	select_detail    string
	logs_title       string
	logs_detail      string
	term_title       string
	term_detail      string
	theme_auto       string
	theme_light      string
	theme_dark       string
	lang_toggle      string
	mock_word        string
	engine_running   string
	engine_starting  string
	engine_stopped   string
	engine_unreach   string
	state_running    string
	state_paused     string
	state_stopped    string
	f_id             string
	f_state          string
	f_ports          string
	f_uptime         string
	f_cpu            string
	f_mem            string
	f_rx             string
	f_tx             string
	f_host_port      string
	f_guest_port     string
	socket_word      string
	poll_word        string
	wire_word        string
	theme_word       string
	sec_workspace    string
	sec_resources    string
	sec_system       string
	powered          string
	empty_hint       string
}

fn text_for(lang Lang) Text {
	return if lang == .zh { zh_text() } else { en_text() }
}

fn en_text() Text {
	return Text{
		tagline:          'container runtime · arm64'
		nav:              ['Containers', 'Images', 'Volumes', 'Runtime']
		tabs:             ['Logs', 'Inspect', 'Stats', 'Terminal']
		containers_title: 'Containers'
		btn:              ['start', 'stop', 'kill']
		cols:             ['NAME', 'IMAGE', 'STATE', 'CPU', 'MEM', 'PORTS']
		no_containers:    'no containers'
		select_hint:      'select a container to inspect'
		select_detail:    'the inspector follows the selected row'
		logs_title:       'logs are not on the wire yet'
		logs_detail:      'the daemon writes ~/.capybara/capybara.log; the binary protocol has no stream_logs reply.'
		term_title:       'terminal is not wired yet'
		term_detail:      'attach needs a TTY channel; the stats socket answers one opcode at a time.'
		theme_auto:       'auto'
		theme_light:      'light'
		theme_dark:       'dark'
		lang_toggle:      '中文'
		mock_word:        'mock'
		engine_running:   'running'
		engine_starting:  'starting'
		engine_stopped:   'stopped'
		engine_unreach:   'unreachable'
		state_running:    'running'
		state_paused:     'paused'
		state_stopped:    'stopped'
		f_id:             'id'
		f_state:          'state'
		f_ports:          'ports'
		f_uptime:         'uptime'
		f_cpu:            'cpu'
		f_mem:            'mem'
		f_rx:             'rx'
		f_tx:             'tx'
		f_host_port:      'host port'
		f_guest_port:     'guest port'
		socket_word:      'socket'
		poll_word:        'poll'
		wire_word:        'wire'
		theme_word:       'theme'
		sec_workspace:    'WORKSPACE'
		sec_resources:    'RESOURCES'
		sec_system:       'SYSTEM'
		powered:          'built with V · github.com/vlang/v'
		empty_hint:       'start one with capybara start'
	}
}

fn zh_text() Text {
	return Text{
		zh:               true
		tagline:          '容器运行时 · arm64'
		nav:              ['容器', '镜像', '卷', '运行时']
		tabs:             ['日志', '检查', '统计', '终端']
		containers_title: '容器'
		btn:              ['启动', '停止', '结束']
		cols:             ['名称', '镜像', '状态', 'CPU', '内存', '端口']
		no_containers:    '还没有容器'
		select_hint:      '选一个容器来查看'
		select_detail:    '下面的面板跟着选中的那一行走'
		logs_title:       '日志还没有进二进制协议'
		logs_detail:      '守护进程把日志写在 ~/.capybara/capybara.log；协议里还没有 stream_logs 的回复。'
		term_title:       '终端还没有接上'
		term_detail:      'attach 需要一条 TTY 通道；统计套接字一次只回一个操作码。'
		theme_auto:       '跟随系统'
		theme_light:      '浅色'
		theme_dark:       '深色'
		lang_toggle:      'EN'
		mock_word:        '生成数据'
		engine_running:   '运行中'
		engine_starting:  '启动中'
		engine_stopped:   '已停止'
		engine_unreach:   '连不上'
		state_running:    '运行中'
		state_paused:     '已暂停'
		state_stopped:    '已停止'
		f_id:             '编号'
		f_state:          '状态'
		f_ports:          '端口'
		f_uptime:         '运行时长'
		f_cpu:            'CPU'
		f_mem:            '内存'
		f_rx:             '接收'
		f_tx:             '发送'
		f_host_port:      '宿主端口'
		f_guest_port:     '访客端口'
		socket_word:      '套接字'
		poll_word:        '轮询'
		wire_word:        '协议'
		theme_word:       '主题'
		sec_workspace:    '工作区'
		sec_resources:    '资源'
		sec_system:       '系统'
		powered:          '由 V 构建 · github.com/vlang/v'
		empty_hint:       '先用 capybara start 起一个'
	}
}

// Same precedence as the CLI: an explicit non-Chinese locale wins, so a
// Chinese machine running with LANG=C stays English.
fn detect_lang() Lang {
	for key in ['LC_ALL', 'LC_MESSAGES', 'LANG'] {
		if v := os.getenv_opt(key) {
			return if v.starts_with('zh') { Lang.zh } else { Lang.en }
		}
	}
	$if macos {
		r := os.exec(['defaults', 'read', '-g', 'AppleLanguages'])
		if r.exit_code == 0 && r.output.contains('zh') {
			return .zh
		}
	}
	return .en
}

fn lang_from_flag(s string) ?Lang {
	return match s {
		'en' { Lang.en }
		'zh' { Lang.zh }
		else { none }
	}
}

fn theme_from_flag(s string) ?ThemeMode {
	return match s {
		'auto' { ThemeMode.auto }
		'light' { ThemeMode.light }
		'dark' { ThemeMode.dark }
		else { none }
	}
}

fn (t &Text) engine_word(engine ipc.EngineState, connected bool) string {
	if !connected {
		return t.engine_unreach
	}
	return match engine {
		.up { t.engine_running }
		.starting { t.engine_starting }
		.down { t.engine_stopped }
	}
}

fn (t &Text) state_word(c ipc.ContainerInfo) string {
	return match c.state_enum() {
		.running { t.state_running }
		.paused { t.state_paused }
		.stopped { t.state_stopped }
	}
}

fn (t &Text) summary(total int, running int) string {
	if t.zh {
		return '共 ${total} 个 · 运行 ${running} 个'
	}
	return '${total} total · ${running} running'
}

fn (t &Text) headline(total int, running int) string {
	if t.zh {
		return '${running} 个运行中，共 ${total} 个'
	}
	return '${running} running of ${total}'
}

fn (t &Text) footer(engine string, cpu f32, mem f32, uptime string) string {
	if t.zh {
		return '引擎 ${engine} · CPU ${cpu:.1f}% · 内存 ${mem:.0f} MiB · 已运行 ${uptime}'
	}
	return 'engine ${engine} · cpu ${cpu:.1f}% · mem ${mem:.0f} MiB · up ${uptime}'
}

fn (t &Text) footer_unreachable(err string) string {
	if t.zh {
		return '引擎连不上 · ${err}'
	}
	return 'engine unreachable · ${err}'
}

fn (t &Text) theme_name(mode ThemeMode) string {
	return match mode {
		.auto { t.theme_auto }
		.light { t.theme_light }
		.dark { t.theme_dark }
	}
}

fn (t &Text) toast_select_first() string {
	return if t.zh { '先选一个容器' } else { 'select a container first' }
}

fn (t &Text) toast_not_wired(section string) string {
	return if t.zh {
		'${section}还没有进二进制协议'
	} else {
		'${section} are not in the binary protocol yet'
	}
}

fn (t &Text) toast_unreachable(socket string, err string) string {
	return if t.zh { '连不上 ${socket}：${err}' } else { 'cannot reach ${socket}: ${err}' }
}

fn (t &Text) toast_fallback(socket string) string {
	return if t.zh {
		'${socket} 上没有守护进程，先看生成的数据'
	} else {
		'no daemon at ${socket}, showing generated data'
	}
}

fn (t &Text) toast_sent(verb string, name string) string {
	return if t.zh { '已对 ${name} 发送「${verb}」' } else { '${verb} sent for ${name}' }
}

fn (t &Text) toast_failed(verb string, name string, err string) string {
	return if t.zh { '${name} 的「${verb}」失败：${err}' } else { '${verb} ${name}: ${err}' }
}
