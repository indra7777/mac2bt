cask "mac2bt" do
  version "0.6.7"
  sha256 "74ee6419d95c4c57e54b999c0ff811621acdfc411e79f1c6f9ebbcd9919a0906"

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
