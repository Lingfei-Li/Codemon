cask "codemon" do
  version "1.4"
  sha256 "aab5d749c67ebdb8953b49ef3ee85eb420640ed26d4969696f46ac67029bac07"

  url "https://github.com/Lingfei-Li/Codemon/releases/download/v#{version}/Codemon-v#{version}.dmg",
      verified: "github.com/Lingfei-Li/Codemon/"
  name "Codemon"
  desc "Menu-bar monitor for Codex, Claude Code, and Antigravity"
  homepage "https://codemon.io/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Codemon.app"

  zap trash: [
    "~/Library/Preferences/com.lingfei-li.Codemon.plist",
    "~/Library/Application Support/Codemon",
    "~/Library/Caches/com.lingfei-li.Codemon",
  ]
end
