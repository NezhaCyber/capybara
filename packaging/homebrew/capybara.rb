# Homebrew formula for capybara.
#
# This file is the source of truth; a tap repository holds a copy at
# Formula/capybara.rb. To publish:
#
#   git clone https://github.com/NezhaCyber/homebrew-tap
#   cp packaging/homebrew/capybara.rb homebrew-tap/Formula/capybara.rb
#   # fill url + sha256 from the release workflow's job summary
#   git -C homebrew-tap commit -am "capybara 0.1.0" && git -C homebrew-tap push
#
# Users then run:
#
#   brew tap NezhaCyber/tap
#   brew install capybara
#
# Building from source in the formula is deliberate. It needs no notarisation
# and no quarantine handling: the compiler runs locally, and `make sign` puts
# the virtualization entitlement on the result before it is installed.

class Capybara < Formula
  desc "Container runtime host for Apple Silicon, written in assembly"
  homepage "https://github.com/NezhaCyber/capybara"
  url "https://github.com/NezhaCyber/capybara/archive/refs/tags/v0.2.2.tar.gz"
  sha256 "4a4d9fc6267e54085a9863be55c63520f04efcdfc9f12479bdb5b1928da28d59"
  license "MIT"
  head "https://github.com/NezhaCyber/capybara.git", branch: "main"

  depends_on :macos
  depends_on arch: :arm64

  def install
    system "make", "host"
    system "make", "mcp"
    system "make", "sign"
    bin.install "build/capybara"
    bin.install "build/capybara-mcp"
    pkgshare.install "capybara.entitlements"
  end

  def caveats
    <<~EOS
      Start it. The guest image is fetched from the release on first run:

        capybara start

      Then point the Docker CLI at the proxy:

        export DOCKER_HOST=unix://$HOME/.capybara/docker.sock

      To let an MCP client drive capybara, add the snippet this prints to its
      config file:

        capybara-mcp --print-config
    EOS
  end

  test do
    assert_match "capybara", shell_output("#{bin}/capybara version")
    assert_match "usage: capybara", shell_output("#{bin}/capybara help")
    assert_match "mcpServers", shell_output("#{bin}/capybara-mcp --print-config")
  end
end
