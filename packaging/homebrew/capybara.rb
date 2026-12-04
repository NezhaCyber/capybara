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
  url "https://github.com/NezhaCyber/capybara/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "REPLACE_WITH_SOURCE_ARCHIVE_SHA256"
  # No licence chosen yet. Add `license "..."` with an SPDX identifier before
  # sending this to homebrew-core; a personal tap does not require it.
  head "https://github.com/NezhaCyber/capybara.git", branch: "main"

  depends_on :macos
  depends_on arch: :arm64

  def install
    system "make", "host"
    system "make", "sign"
    bin.install "build/capybara"
    pkgshare.install "capybara.entitlements"
  end

  def caveats
    <<~EOS
      capybara needs an arm64 Linux kernel image to boot a guest:

        mkdir -p ~/.capybara
        cp /path/to/Image ~/.capybara/vmlinuz

      Then point the Docker CLI at the proxy:

        export DOCKER_HOST=unix://$HOME/.capybara/docker.sock
    EOS
  end

  test do
    assert_match "capybara", shell_output("#{bin}/capybara version")
    assert_match "usage: capybara", shell_output("#{bin}/capybara help")
  end
end
