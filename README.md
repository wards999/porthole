# Porthole

A small menu bar app for Apple Silicon Macs (macOS 26 or later):

- **The red button quits.** Closing an app's last window with the red button quits the app. Apps on the *Never Quit* list are left alone.
- **Window previews in the Dock.** Point at an app's Dock icon to see its open windows. Rest on one to see the whole window where it is, click to go to it, or minimize, close (middle-click works too) or fill the screen with it from there.
- **Dock clicks, if you turn them on.** Clicking the Dock icon of the app in front minimizes its window, like the Windows taskbar.

*Settings…* in the menu opens a window for the preview options, Dock clicks, the *Never Quit* list and the rest.

It does nothing until you click the mouse or point at the Dock, and pictures are kept only while they are on screen.

## Good to know

- Only the red button counts, and Command-W if you turn that on in Settings. An app closing its own windows never quits anything.
- Letting go of the mouse away from the red button leaves everything as it was.
- A browser stays open while web apps installed from it, such as Chrome's or Brave's, are open, because they would close with it.
- Apps that live only in the menu bar keep running when their window closes. Those that stay in the Dock too are quit, unless you choose to keep them in *Settings…*.
- Windows that are minimized or on another desktop still count as open. The exception is a window whose own red button only minimizes it, as Ferry's does: that counts as closed.
- Quitting is the ordinary kind, so apps still ask about unsaved work.
- Finder is never quit.
- Calculator, System Settings and a few other apps quit by themselves when their window closes. *Never Quit* can't prevent that.
- Previews are still pictures, taken fresh each time. Windows on other desktops can be opened from a preview but not closed.

## Permissions

- **Accessibility**, to notice the red button and the Dock.
- **Screen Recording**, for the pictures. Without it, previews show titles and app icons, and the whole window can't be shown.

If either is missing, a setup window explains it and brings up the right macOS dialog.

Nothing is saved or sent anywhere. The only time Porthole uses the internet is when you choose *Check for Updates…*, which asks GitHub for the newest version. The app isn't notarized by Apple, so the first time, open it from System Settings > Privacy & Security > Open Anyway.

## Building

`bash scripts/build-app.sh` on a Mac with Xcode 26. `scripts/test-app.sh` works the finished app with a real pointer, on build machines only.
