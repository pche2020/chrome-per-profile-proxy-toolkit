{
  "manifest_version": 3,
  "name": __EXT_NAME_JSON__,
  "version": "2.0.0",
  "description": "Per-Profile Proxy & IP Isolation Guard v2.0: dedicated local Clash listener, Fail-Closed kill-switch, WebRTC UDP leak protection, and startup default lock.",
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
