cask "mac2bt" do
  version "0.6.8"
  sha256 "d8b750fcb0a3ca22cb0f7dc9515b67a2e401f39356ed09555d7a1645ff6d40f4"

  url "https://github.com/indra7777/mac2bt/releases/download/v#{version}/Mac2BT-v#{version}.zip"
  name "Mac2BT"
  desc "Control Samsung Galaxy phones (or DeX) using MacBook keyboard and trackpad over Bluetooth HID"
  homepage "https://github.com/indra7777/mac2bt"

  depends_on macos: :ventura

  app "Mac2BT.app"

  uninstall quit: "com.local.mac2bt"

  zap trash: [
    "~/Library/Logs/mac2bt.log",
    "~/Library/Preferences/com.local.mac2bt.plist",
  ]

  caveats <<~EOS
    On macOS 27.3+, grant Mac2BT input access in:
      System Settings -> Privacy & Security -> System & App Protection Override
  EOS
end
