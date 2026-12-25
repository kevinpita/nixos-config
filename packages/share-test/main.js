const { app, BrowserWindow, desktopCapturer, session } = require("electron");
const path = require("node:path");

app.setName("share-test");
app.commandLine.appendSwitch("enable-features", "WebRTCPipeWireCapturer");

app.whenReady().then(() => {
  // Slack 4.53 answers a share request on Wayland the same way: it asks the
  // portal for windows and screens, and shares the first source it returns.
  session.defaultSession.setDisplayMediaRequestHandler((_request, callback) => {
    desktopCapturer
      .getSources({ types: ["window", "screen"] })
      .then((sources) => callback(sources.length > 0 ? { video: sources[0] } : null))
      .catch(() => callback(null));
  });
  new BrowserWindow({ width: 1100, height: 900 }).loadFile(path.join(__dirname, "index.html"));
});

app.on("window-all-closed", () => app.quit());
