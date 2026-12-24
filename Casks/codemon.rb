cask "codemon" do
  version "1.4.1"
  sha256 "847c0237217598aac9d5bff1fc87dbd8844a3e3c60b50ff9e3bbce66cc315a2d"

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
