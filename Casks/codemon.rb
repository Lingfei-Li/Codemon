cask "codemon" do
  version "1.5"
  sha256 "472d1a7d141f0e2c8b5d564a433610a8828329869ebbc9018a93028d9dbd4734"

  url "https://github.com/Lingfei-Li/Codemon/releases/download/v#{version}/Codemon-v#{version}.dmg"
  name "Codemon"
  desc "Menu-bar monitor for Codex, Claude Code, and Antigravity"
  homepage "https://codemon.io/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sonoma

  app "Codemon.app"

  zap trash: [
    "~/Library/Preferences/com.lingfei-li.Codemon.plist",
    "~/Library/Application Support/Codemon",
    "~/Library/Caches/com.lingfei-li.Codemon",
  ]
end
