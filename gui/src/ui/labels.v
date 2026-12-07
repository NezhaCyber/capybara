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
	zh                        bool
	tagline                   string
	nav                       []string
	tabs                      []string
	containers_title          string
	btn                       []string
	cols                      []string
	no_containers             string
	select_hint               string
	select_detail             string
	logs_title                string
	logs_detail               string
	term_title                string
	term_detail               string
	theme_auto                string
	theme_light               string
	theme_dark                string
	lang_toggle               string
	mock_word                 string
	engine_name               string
	engine_running            string
	engine_starting           string
	engine_stopped            string
	engine_unreach            string
	state_running             string
	state_paused              string
	state_stopped             string
	f_id                      string
	f_state                   string
	f_ports                   string
	f_uptime                  string
	f_cpu                     string
	f_mem                     string
	f_conns                   string
	f_rx                      string
	f_tx                      string
	f_host_port               string
	f_guest_port              string
	socket_word               string
	poll_word                 string
	wire_word                 string
	theme_word                string
	sec_workspace             string
	sec_resources             string
	sec_system                string
	powered                   string
	empty_hint                string
	mock_data                 string
	no_selection_title        string
	no_selection_detail       string
	containers_desc           string
	images_desc               string
	running_word              string
	disk_word                 string
	image_cols                []string
	images_unavailable        string
	images_empty_title        string
	images_empty_detail       string
	delete_word               string
	cancel_word               string
	dlg_container_title       string
	dlg_image_title           string
	image_word                string
	no_image_selection_title  string
	no_image_selection_detail string
	details_word              string
	f_tags                    string
	f_size                    string
	f_created                 string
}

fn text_for(lang Lang) Text {
	return if lang == .zh { zh_text() } else { en_text() }
}

fn en_text() Text {
	return Text{
		tagline:                   'container runtime · arm64'
		nav:                       ['Containers', 'Images', 'Volumes', 'Runtime']
		tabs:                      ['Overview', 'Logs', 'Terminal']
		containers_title:          'Containers'
		btn:                       ['Start', 'Stop', 'Kill']
		cols:                      ['Name', 'Image', 'State', 'CPU', 'Memory', 'Ports']
		no_containers:             'No containers'
		select_hint:               'select a container to inspect'
		select_detail:             'the inspector follows the selected row'
		logs_title:                'Logs are not available yet'
		logs_detail:               'The capybara control socket does not stream container logs yet. The daemon writes its own log to ~/.capybara/capybara.log.'
		term_title:                'Terminal is not available yet'
		term_detail:               'Attaching a TTY needs a channel the control socket does not carry yet.'
		theme_auto:                'Auto'
		theme_light:               'Light'
		theme_dark:                'Dark'
		lang_toggle:               'ZH'
		mock_word:                 'mock'
		engine_name:               'Engine'
		engine_running:            'running'
		engine_starting:           'starting'
		engine_stopped:            'stopped'
		engine_unreach:            'unreachable'
		state_running:             'running'
		state_paused:              'paused'
		state_stopped:             'stopped'
		f_id:                      'id'
		f_state:                   'state'
		f_ports:                   'ports'
		f_uptime:                  'uptime'
		f_cpu:                     'cpu'
		f_mem:                     'mem'
		f_conns:                   'connections'
		f_rx:                      'rx'
		f_tx:                      'tx'
		f_host_port:               'host port'
		f_guest_port:              'guest port'
		socket_word:               'socket'
		poll_word:                 'poll'
		wire_word:                 'wire'
		theme_word:                'Theme'
		sec_workspace:             'WORKSPACE'
		sec_resources:             'RESOURCES'
		sec_system:                'SYSTEM'
		powered:                   'built with V · github.com/vlang/v'
		empty_hint:                'Containers started in capybara show up here'
		mock_data:                 'mock data'
		no_selection_title:        'No container selected'
		no_selection_detail:       'Select a container to see its state, ports and usage.'
		containers_desc:           'Manage the containers running in the capybara runtime.'
		images_desc:               'Images available to the capybara runtime.'
		running_word:              'Running'
		disk_word:                 'Disk'
		image_cols:                ['Repository', 'Image ID', 'Size', 'Created']
		images_unavailable:        'Images are unavailable'
		images_empty_title:        'No images'
		images_empty_detail:       'Images pulled in capybara show up here.'
		delete_word:               'Delete'
		cancel_word:               'Cancel'
		dlg_container_title:       'Delete container?'
		dlg_image_title:           'Delete image?'
		image_word:                'Image'
		no_image_selection_title:  'No image selected'
		no_image_selection_detail: 'Select an image to see its tags, size and creation time.'
		details_word:              'Details'
		f_tags:                    'tags'
		f_size:                    'size'
		f_created:                 'created'
	}
}

fn zh_text() Text {
	return Text{
		zh:                        true
		tagline:                   '容器运行时 · arm64'
		nav:                       ['容器', '镜像', '卷', '运行时']
		tabs:                      ['概览', '日志', '终端']
		containers_title:          '容器'
		btn:                       ['启动', '停止', '结束']
		cols:                      ['名称', '镜像', '状态', 'CPU', '内存', '端口']
		no_containers:             '还没有容器'
		select_hint:               '选一个容器来查看'
		select_detail:             '下面的面板跟着选中的那一行走'
		logs_title:                '日志暂不可用'
		logs_detail:               'capybara 控制套接字还没有提供容器日志流。守护进程自己的日志写在 ~/.capybara/capybara.log。'
		term_title:                '终端暂不可用'
		term_detail:               'attach 需要一条控制套接字目前还不提供的 TTY 通道。'
		theme_auto:                '跟随系统'
		theme_light:               '浅色'
		theme_dark:                '深色'
		lang_toggle:               'EN'
		mock_word:                 '生成数据'
		engine_name:               '引擎'
		engine_running:            '运行中'
		engine_starting:           '启动中'
		engine_stopped:            '已停止'
		engine_unreach:            '连不上'
		state_running:             '运行中'
		state_paused:              '已暂停'
		state_stopped:             '已停止'
		f_id:                      '编号'
		f_state:                   '状态'
		f_ports:                   '端口'
		f_uptime:                  '运行时长'
		f_cpu:                     'CPU'
		f_mem:                     '内存'
		f_conns:                   '连接'
		f_rx:                      '接收'
		f_tx:                      '发送'
		f_host_port:               '宿主端口'
		f_guest_port:              '访客端口'
		socket_word:               '套接字'
		poll_word:                 '轮询'
		wire_word:                 '协议'
		theme_word:                '主题'
		sec_workspace:             '工作区'
		sec_resources:             '资源'
		sec_system:                '系统'
		powered:                   '由 V 构建 · github.com/vlang/v'
		empty_hint:                '在 capybara 里启动的容器会出现在这里'
		mock_data:                 '生成数据'
		no_selection_title:        '未选择容器'
		no_selection_detail:       '选择一个容器，查看状态、端口和资源用量。'
		containers_desc:           '管理 capybara 运行时中的容器。'
		images_desc:               'capybara 运行时中可用的镜像。'
		running_word:              '运行中'
		disk_word:                 '磁盘'
		image_cols:                ['仓库', '镜像 ID', '大小', '创建时间']
		images_unavailable:        '镜像不可用'
		images_empty_title:        '还没有镜像'
		images_empty_detail:       '在 capybara 里拉取的镜像会出现在这里。'
		delete_word:               '删除'
		cancel_word:               '取消'
		dlg_container_title:       '删除容器？'
		dlg_image_title:           '删除镜像？'
		image_word:                '镜像'
		no_image_selection_title:  '未选择镜像'
		no_image_selection_detail: '选择一个镜像，查看标签、大小和创建时间。'
		details_word:              '详情'
		f_tags:                    '标签'
		f_size:                    '大小'
		f_created:                 '创建时间'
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
	return '${total} containers · ${running} running'
}

fn (t &Text) headline(total int, running int) string {
	if t.zh {
		return '${running} 个运行中，共 ${total} 个'
	}
	return '${running} running of ${total}'
}

fn (t &Text) footer(engine string, mem f32, uptime string, conns int) string {
	if t.zh {
		return '引擎 ${engine} · 内存 ${mem:.0f} MiB · 已运行 ${uptime} · 连接 ${conns}'
	}
	return 'engine ${engine} · mem ${mem:.0f} MiB · up ${uptime} · conns ${conns}'
}

fn (t &Text) footer_unreachable(err string) string {
	if t.zh {
		return '引擎连不上 · ${err}'
	}
	return 'engine unreachable · ${err}'
}

fn (t &Text) images_summary(n int) string {
	if t.zh {
		return '共 ${n} 个镜像'
	}
	return if n == 1 { '1 image' } else { '${n} images' }
}

fn (t &Text) dlg_container_detail(name string) string {
	if t.zh {
		return '这会永久删除「${name}」及其可写层，无法撤销。'
	}
	return 'This permanently removes "${name}" and its writable layer. This cannot be undone.'
}

fn (t &Text) dlg_image_detail(name string) string {
	if t.zh {
		return '这会把「${name}」从 capybara 中删除。请先删除使用它的容器。'
	}
	return 'This removes "${name}" from the capybara runtime. Remove any containers using it first.'
}

fn (t &Text) toast_deleted(name string) string {
	if t.zh {
		return '已删除 ${name}'
	}
	return '${name} deleted'
}

fn (t &Text) toast_delete_failed(name string, err string) string {
	if t.zh {
		return '删除 ${name} 失败：${err}'
	}
	return 'could not delete ${name}: ${err}'
}

fn (t &Text) updated_label(secs int) string {
	if t.zh {
		if secs < 2 {
			return '刚刚更新'
		}
		return '更新于 ${secs} 秒前'
	}
	if secs < 2 {
		return 'Updated just now'
	}
	return 'Updated ${secs}s ago'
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
