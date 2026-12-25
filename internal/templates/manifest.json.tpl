{
  "manifest_version": 3,
  "name": __EXT_NAME_JSON__,
  "version": "2.0.1",
  "minimum_chrome_version": "120",
  "incognito": "not_allowed",
  "description": "Per-Profile Proxy & IP Isolation Guard v2.0.1: dedicated local Clash listener, control-loss detection, Fail-Closed kill-switch, and WebRTC UDP shield.",
  "permissions": [
    "proxy",
    "privacy",
    "storage"
  ],
  "action": {
    "default_title": __EXT_NAME_JSON__,
    "default_popup": "popup.html"
  },
  "background": {
    "service_worker": "background.js"
  }
}
