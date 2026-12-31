cask "mac2bt" do
  version "0.6.0"
  sha256 "REPLACE_WITH_SHA256"

  url "https://github.com/indra7777/mac2bt/releases/download/v#{version}/Mac2BT-v#{version}.zip"
  name "Mac2BT"
  desc "Control Samsung Galaxy phones (or DeX) using MacBook keyboard and trackpad over Bluetooth HID"
  homepage "https://github.com/indra7777/mac2bt"

  depends_on macos: ">= :ventura"

  app "Mac2BT.app"

  caveats <<~EOS
    On macOS 27.3+, grant Mac2BT input access in:
      System Settings -> Privacy & Security -> System & App Protection Override
  EOS
end
