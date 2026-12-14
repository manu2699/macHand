// Fills in the links from config.js. A link whose address is not ready yet says so instead of going nowhere.
(function () {
  var site = window.SITE;
  var hasRepo = site.repo !== "OWNER/REPO";
  var repo = "https://github.com/" + site.repo;
  var urls = {
    repo: hasRepo && repo,
    dmg: hasRepo && repo + "/releases/latest/download/MacHands.dmg",
    apk: hasRepo && repo + "/releases/latest/download/MacHands.apk",
    releases: hasRepo && repo + "/releases",
    issues: hasRepo && repo + "/issues",
    play: site.playLive && site.playUrl,
  };
  document.querySelectorAll("[data-link]").forEach(function (a) {
    var url = urls[a.dataset.link];
    if (url) {
      a.href = url;
      a.removeAttribute("aria-disabled");
      a.removeAttribute("role");
      var live = a.querySelector("[data-live]");
      if (live) live.textContent = live.dataset.live;
    }
  });
})();
