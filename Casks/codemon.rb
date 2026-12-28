cask "codemon" do
  version "1.7"
  sha256 "5d8df2a9a8c98001e43efc3410c6e82b74c19505b580980e3c839633d16b6910"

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
