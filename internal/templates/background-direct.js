function apply() {
  chrome.proxy.settings.set(
    {
      value: { mode: "system" },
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
