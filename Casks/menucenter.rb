cask "menucenter" do
  version "2.3.1"
  sha256 :no_check

  url "https://github.com/Answer-version/MenuCenter/releases/download/v#{version}/MenuCenter-macOS-universal.zip"
  name "MenuCenter"
  desc "Lightweight, native macOS Control Center-style menu bar manager"
  homepage "https://github.com/Answer-version/MenuCenter"

  depends_on macos: ">= :sonoma"

  app "MenuCenter.app"
end
