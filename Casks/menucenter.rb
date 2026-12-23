cask "menucenter" do
  version "2.8.0"
  sha256 "5bdc19a1434666b0e37563b9065ee80098f7255f1afe757aca9079f5c5cc5b2c"

  url "https://github.com/Answer-version/MenuCenter/releases/download/v#{version}/MenuCenter-macOS-universal.zip"
  name "MenuCenter"
  desc "Lightweight, native macOS Control Center-style menu bar manager"
  homepage "https://github.com/Answer-version/MenuCenter"

  depends_on macos: ">= :sonoma"

  app "MenuCenter.app"
end
