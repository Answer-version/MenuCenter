cask "menucenter" do
  version "2.8.0"
  sha256 "5eae2924c5b8fc8ef2305e29ffa81ae5c3aedb12708ec103602333e390c46a79"

  url "https://github.com/Answer-version/MenuCenter/releases/download/v#{version}/MenuCenter-macOS-universal.zip"
  name "MenuCenter"
  desc "Lightweight, native macOS Control Center-style menu bar manager"
  homepage "https://github.com/Answer-version/MenuCenter"

  depends_on macos: ">= :sonoma"

  app "MenuCenter.app"
end
