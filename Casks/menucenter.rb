cask "menucenter" do
  version "2.7.0"
  sha256 "f1301df42447aea2d5374e13e842358df69340e80262ff0eca93bb842ba2179a"

  url "https://github.com/Answer-version/MenuCenter/releases/download/v#{version}/MenuCenter-macOS-universal.zip"
  name "MenuCenter"
  desc "Lightweight, native macOS Control Center-style menu bar manager"
  homepage "https://github.com/Answer-version/MenuCenter"

  depends_on macos: ">= :sonoma"

  app "MenuCenter.app"
end
