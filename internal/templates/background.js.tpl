const PAC = `function FindProxyForURL(url, host) {
  if (host === "127.0.0.1" || host === "localhost" || host === "::1" || host === "[::1]") {
    return "DIRECT";
  }
  return "PROXY 127.0.0.1:__PORT__; DIRECT";
}`;

function apply() {
  chrome.proxy.settings.set(
    {
      value: { mode: "pac_script", pacScript: { data: PAC, mandatory: false } },
      scope: "regular"
    },
    () => {
      chrome.proxy.settings.get({}, (d) => {
        console.log("proxy level:", d.levelOfControl, JSON.stringify(d.value));
      });
    }
  );
}

chrome.runtime.onInstalled.addListener(apply);
chrome.runtime.onStartup.addListener(apply);
apply();
