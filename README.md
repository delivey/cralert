# Cralert

A macOS menu bar app for Grafana alerts. It shows what is firing and what fired in the last 48 hours. When a critical alert fires or resolves, it shows a popup and plays a sound.

![Firing](docs/firing.png)

<p>
  <img src="docs/menu-bar.png" width="49%" alt="Menu bar">
  <img src="docs/popups.png" width="49%" alt="Popups">
</p>

![History](docs/history.png)
![Settings](docs/settings.png)

## Install

Requires macOS 26 and Xcode 26.

```sh
./build.sh install   # builds Cralert.app, copies it to /Applications, opens it
```

In Settings, set your Grafana URL and a service account token with read access to alerting and annotations. The token is kept in Keychain. Developer mode shows mock alerts, so you can work on the UI without Grafana.

`CrAlert --selftest` runs the built-in checks. `CrAlert --screenshots docs` renders these images from mock data.
