# Termux package build recipe (termux-packages format) for capybara.
TERMUX_PKG_HOMEPAGE=https://github.com/NezhaCyber/capybara
TERMUX_PKG_DESCRIPTION="Lightweight local container runtime host and MCP server"
TERMUX_PKG_LICENSE="MIT"
TERMUX_PKG_MAINTAINER="@NezhaCyber"
TERMUX_PKG_VERSION="0.2.3"
TERMUX_PKG_SRCURL=https://github.com/NezhaCyber/capybara/archive/refs/tags/v${TERMUX_PKG_VERSION}.tar.gz
TERMUX_PKG_DEPENDS="curl"
TERMUX_PKG_SUGGESTS="qemu-system-aarch64-headless, docker"
TERMUX_PKG_BUILD_IN_SRC=true

termux_step_make() {
    make PLAT=termux CC="$CC" LDFLAGS="$LDFLAGS" all
}

termux_step_make_install() {
    make PLAT=termux INSTALL_PREFIX="$TERMUX_PREFIX" install
}
