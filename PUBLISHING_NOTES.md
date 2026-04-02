# Publishing Notes

## Recommended Repository Name

`JoyControl`

## Recommended GitHub Description

`An app for controlling Nintendo Switch from a Mac via Raspberry Pi.`

## Recommended Topics

- macos
- raspberry-pi
- nintendo-switch
- bluetooth
- automation
- swift
- python
- joycontrol

## Suggested Update Text

Latest update:

- Fixed several connection and reconnection bugs in the macOS app
- Improved Pi-side macro loop stability
- Added a friendly system sound when a finite loop finishes normally
- Added support for forwarding input from a controller connected directly to the Mac
- Controllers such as a PS5 controller can now be used through the full chain:
  `Mac controller -> JoyControl macOS app -> Raspberry Pi -> Nintendo Switch`

## Before Publishing

- Confirm the repository visibility you want
- Review the bundled `LICENSE`
- Review `README.md` and the screenshot at the top
- Decide whether you want to keep `work/joycontrol-macos` as the source location or flatten the structure later

## Included Public Assets

- macOS app source under `work/joycontrol-macos`
- Raspberry Pi bridge under `Pi`
- example macros under `samples`
- screenshot under `docs/images/app-screenshot.png`

## Upload Options

### Option 1: GitHub Web UI

1. Create a new repository named `JoyControl`
2. Upload the contents of this folder
3. Keep the repository root as-is

### Option 2: Git CLI

```bash
git init
git add .
git commit -m "Initial public release"
git branch -M main
git remote add origin <YOUR_GITHUB_REPO_URL>
git push -u origin main
```

## Note About Authentication

If you want automated upload from this machine, prepare one of the following:

- a GitHub personal access token for HTTPS push
- an SSH private key that has access to your GitHub account
