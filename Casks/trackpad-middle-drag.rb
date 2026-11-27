cask "trackpad-middle-drag" do
  version :latest
  sha256 :no_check

  url "https://github.com/wereniha/middleclick/releases/latest/download/TrackpadMiddleDrag.zip"
  name "Trackpad Middle Drag"
  desc "Three-finger trackpad tap, click and drag as the middle mouse button"
  homepage "https://github.com/wereniha/middleclick"

  depends_on macos: ">= :ventura"

  app "TrackpadMiddleDrag.app"

  # The app is ad-hoc signed (no Apple Developer ID), so Gatekeeper would
  # refuse to open it while the quarantine attribute is set.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/TrackpadMiddleDrag.app"]
  end

  uninstall quit:       "local.TrackpadMiddleDrag",
            login_item: "TrackpadMiddleDrag"

  zap trash: [
    "~/Library/Logs/TrackpadMiddleDrag.log",
    "~/Library/Preferences/local.TrackpadMiddleDrag.plist",
  ]

  caveats <<~EOS
    Grant Accessibility permission:
      System Settings > Privacy & Security > Accessibility > TrackpadMiddleDrag

    After every reinstall or upgrade remove the app from that list with "-"
    and add it again: the permission is tied to the app's signature.
  EOS
end
