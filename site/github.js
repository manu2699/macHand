// The GitHub corner: turns the short form into a pre-filled "new issue" page on GitHub.
(function () {
  var site = window.SITE;
  var form = document.getElementById("gh-form");
  var note = document.getElementById("gh-note");
  var ready = site.repo !== "OWNER/REPO";

  form.addEventListener("submit", function (e) {
    e.preventDefault();
    if (!ready) {
      note.textContent = "Issues open once the repository is published.";
      return;
    }
    var kind = form.elements.kind.value;
    var title = form.elements.title.value.trim();
    var details = form.elements.details.value.trim();
    var body = (details || "_No details given._") + "\n\n---\n_" + kind + ", sent from the MacHands website._";
    var url = "https://github.com/" + site.repo + "/issues/new" +
      "?title=" + encodeURIComponent(kind + ": " + title) +
      "&body=" + encodeURIComponent(body);
    window.open(url, "_blank", "noopener");
    form.reset();
    note.textContent = "Opened on GitHub. Check it there, then press Submit new issue.";
  });
})();
