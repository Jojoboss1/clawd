# Template for the Homebrew cask in github.com/Jojoboss1/homebrew-tap (Casks/clawd.rb).
# release.sh fills in the version and checksum and publishes it; don't edit the copy in the tap by hand.
cask "clawd" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/Jojoboss1/clawd/releases/download/v#{version}/Clawd-#{version}.zip"
  name "Clawd"
  desc "Desktop buddy that thinks along with Claude Code and Codex and shows your usage"
  homepage "https://github.com/Jojoboss1/clawd"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :tahoe"

  app "Clawd.app"

  uninstall quit: "app.clawd.desktop"

  zap trash: [
    "~/Library/Application Support/Clawd",
    "~/Library/Caches/app.clawd.desktop",
    "~/Library/Preferences/app.clawd.desktop.plist",
  ]

  caveats <<~EOS
    Clawd isn't notarized by Apple yet, so the first time you open it macOS says
    it can't check it. Click Done, then open System Settings > Privacy & Security,
    scroll down and click "Open Anyway" next to the message about Clawd.
    You only need to do this once per version.

    If you connected your Claude plan, click Disconnect in Clawd's Settings > Sources
    before `brew uninstall --zap clawd`, so Claude Code's status line is put back.
  EOS
end
