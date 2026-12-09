# neara
A Sidecar-like remote desktop.
>[!IMPORTANT]
> This project was indeed written by LLM... I had a lot of skill issues and just asked AI to do it...
> I did tried to 'unslop' the project a bit but it might still be kinda hard to read codes and if it is then I'm very sorry >///<
## Features
- Remote touch display
- Rotation and resize support
- Virtual keyboard that Mac thinks is an actual keyboard (made from scratch to read key up and down :3)
- Orrrrrr..... physical keyboard support!
- Apple Pencil support! Pressure and Tilt and stuffs!
- Physical mouse & trackpad also supported hehe
- If you just want to use your device as another display then you can use it wired through USB-C as well!
## Setup
### macOS
- Install app from GitHub Release
- Run it
- Follow steps
- Done!
### iOS
- Install client from App Store (Yes I spent $100 for this...)
- Run it
- Follow steps
- Done!
### Pairing
- If the Mac is nearby, it should appear on your client right away
You can edit address after pairing too!
- Pairing works like this:
  - Tap the Mac
  - Your Mac shows QR code and you scan with your client device
  - Approve or reject on Mac
  - Done! Yayyyyyyyyy!!
## Building
1. Copy-paste `Local.xcconfig.example` to `Local.xcconfig`
2. Edit the file as your value
3. Open the project file on Xcode
### macOS
4. Build for neara Server
> [!NOTE]
> neara Server requires HID Virtual Device entitlement which requires Apple's approval... If you don't have one then you should uncomment `SERVER_ENTITLEMENTS` in `Local.xcconfig`!
### iOS
4. Build for neara Client
## Maybe...
Consider sponsoring me..? You can do it through GitHub Sponsor or ko-fi!
