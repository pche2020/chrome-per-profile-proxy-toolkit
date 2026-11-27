{
  "manifest_version": 3,
  "name": "__EXT_NAME__",
  "version": "1.0.0",
  "description": "In this Chrome profile only, send traffic to 127.0.0.1:__PORT__ first. If that port is unavailable, fall back to a direct connection. Other accounts are not affected.",
  "permissions": [
    "proxy"
  ],
  "background": {
    "service_worker": "background.js"
  }
}
