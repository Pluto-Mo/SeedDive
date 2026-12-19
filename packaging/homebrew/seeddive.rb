# Homebrew cask template, filled at release: the Release workflow sets `version`
# and `sha256` (the SHA-256 of SeedDive-macOS.dmg as listed in SHA256SUMS) and
# attaches the filled seeddive.rb to the release. The zero placeholder below
# never matches a real download, so an unfilled cask fails closed.
cask "seeddive" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/starixs/SeedDive/releases/download/v#{version}/SeedDive-macOS.dmg",
      verified: "github.com/starixs/SeedDive/"
  name "SeedDive"
  desc "Voice and screen assistant for Doubao Seed"
  homepage "https://starixs.github.io/SeedDive/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "SeedDive.app"

  zap trash: [
    "~/.config/seeddive",
    "~/.seeddive",
    "~/Library/Application Support/SeedDive",
    "~/Library/Logs/SeedDive",
    "~/Library/Preferences/com.starixs.SeedDive.plist",
  ]

  caveats <<~EOS
    SeedDive is not notarized yet. The first time you open it, macOS blocks it:
    open System Settings > Privacy & Security and click Open Anyway.
  EOS
end
