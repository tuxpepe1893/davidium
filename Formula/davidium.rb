class Davidium < Formula
  desc "Privacy browser routing ungoogled-chromium through Tor (Linux MCP tooling)"
  homepage "https://github.com/tuxpepe1893/davidium"
  license "BSD-3-Clause"
  head "https://github.com/tuxpepe1893/davidium.git", branch: "master"

  depends_on :linux

  def install
    pkgshare.install "LICENSE", "NOTICE", "LICENSES", "chromium_version.txt"
    libexec.install "docker/mcp/davidium_mcp.py"
    chmod 0755, libexec/"davidium_mcp.py"
    bin.install_symlink libexec/"davidium_mcp.py" => "davidium-mcp"
  end

  def caveats
    <<~EOS
      This formula installs davidium's MCP launcher (davidium-mcp) and license notices on Linux.
      Full Chromium browser binaries are not included (~60 GB, multi-hour build): build them
      locally or on a self-hosted runner (docker compose --profile build run --rm build), or
      download a release bundle once a tagged release is published.
      macOS and Windows are unsupported.
    EOS
  end

  test do
    assert_match "davidium", shell_output("#{bin}/davidium-mcp --help")
  end
end
