// Sideways scrolling, the hero's trips between the two devices, and the Space preview.
(function () {
  var root = document.documentElement;
  var rail = document.getElementById("rail");
  var track = document.getElementById("track");
  var panels = Array.prototype.slice.call(track.querySelectorAll(".panel"));
  var layers = Array.prototype.slice.call(track.querySelectorAll("[data-depth]"));
  var progress = rail.querySelector(".progress");
  var art = document.getElementById("link-art");
  var calm = matchMedia("(prefers-reduced-motion: reduce)");
  var roomy = matchMedia("(min-width: 1024px) and (min-height: 620px)");
  var sideways = false;
  var distance = 0;
  var frame = 0;

  /* ---------- sideways scroll ---------- */

  function measure() {
    sideways = roomy.matches && !calm.matches;
    root.classList.toggle("sideways", sideways);
    if (sideways) {
      distance = track.scrollWidth - innerWidth;
      rail.style.height = distance + innerHeight + "px";
    } else {
      rail.style.height = "";
      track.style.transform = "";
      layers.forEach(function (el) { el.style.translate = ""; });
    }
    // Side by side there is an answer window to fill, so start with one open.
    if (sideways && !document.querySelector("#faq details[open]")) document.querySelector("#faq details").open = true;
    draw();
  }

  function railTop() { return rail.getBoundingClientRect().top + scrollY; }

  function draw() {
    frame = 0;
    var x = sideways ? Math.min(distance, Math.max(0, scrollY - railTop())) : 0;
    if (sideways) {
      track.style.transform = "translate3d(" + -x + "px,0,0)";
      progress.style.setProperty("--done", distance ? x / distance : 0);
      layers.forEach(function (el) {
        var panel = el.closest(".panel");
        var away = panel.offsetLeft - x;
        if (Math.abs(away) <= innerWidth) el.style.translate = away * el.dataset.depth + "px 0";
      });
    }
    // How far the connection panel has come into view, for drawing the line.
    var amount = sideways
      ? 1 - art.closest(".panel").getBoundingClientRect().left / innerWidth
      : (innerHeight - art.getBoundingClientRect().top) / (innerHeight * 0.6);
    art.style.setProperty("--drawn", calm.matches ? 1 : Math.min(1, Math.max(0, amount)));
  }

  function queue() { if (!frame) frame = requestAnimationFrame(draw); }

  addEventListener("scroll", queue, { passive: true });
  addEventListener("resize", measure);
  addEventListener("load", function () { measure(); goTo(location.hash, "auto"); });
  calm.addEventListener("change", measure);
  roomy.addEventListener("change", measure);

  // A trackpad's sideways swipe moves the panels too, as far as the same swipe up or down would.
  // "instant": the page's smooth scroll-behavior would start an animation per wheel event, each cancelling
  // the last (Safari restarts from where it got to), so a swipe would lose most of its distance.
  rail.addEventListener("wheel", function (e) {
    if (sideways && !e.ctrlKey && Math.abs(e.deltaX) > Math.abs(e.deltaY)) {
      e.preventDefault();
      var unit = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? innerWidth : 1;
      scrollBy({ top: e.deltaX * unit, behavior: "instant" });
    }
  }, { passive: false });

  function scrollToPanel(panel, behavior) {
    scrollTo({ top: railTop() + Math.min(distance, panel.offsetLeft), behavior: calm.matches ? "auto" : behavior });
  }

  // In sideways mode an anchor inside the track is a horizontal position, so work out the scroll for it.
  function goTo(hash, behavior) {
    var target = hash.length > 1 && document.getElementById(hash.slice(1));
    if (!target) return false;
    if (target.tagName === "DETAILS") target.open = true;
    if (!sideways || !track.contains(target)) return false;
    scrollToPanel(target.closest(".panel"), behavior || "smooth");
    return true;
  }

  document.addEventListener("click", function (e) {
    var link = e.target.closest('a[href^="#"]');
    if (!link) return;
    var hash = link.getAttribute("href");
    if (goTo(hash)) {
      e.preventDefault();
      history.pushState(null, "", hash);
    } else {
      var target = document.getElementById(hash.slice(1));
      if (target && target.tagName === "DETAILS") target.open = true;
    }
  });
  addEventListener("hashchange", function () { goTo(location.hash); });

  // Tabbing to something off to the side brings its panel over.
  track.addEventListener("focusin", function (e) {
    if (!sideways || !e.target.matches(":focus-visible")) return;
    var box = e.target.getBoundingClientRect();
    if (box.left < 0 || box.right > innerWidth) scrollToPanel(e.target.closest(".panel"), "auto");
  });

  /* ---------- what is on screen ---------- */

  // A drawing plays its story once: drop .play, force a reflow, add it back. Its resting state is the end.
  function replay(el) {
    el.classList.remove("play");
    void el.getBoundingClientRect();
    el.classList.add("play");
  }
  var drawings = Array.prototype.slice.call(track.querySelectorAll(".art, .link-art"));

  var current = panels[0];
  var watcher = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      var el = entry.target;
      if (!el.classList.contains("panel")) {
        // A drawing plays when it comes on screen (stacked, a panel can be much taller than the screen).
        var on = entry.intersectionRatio >= 0.5;
        if (on && !el.dataset.on) replay(el);
        el.dataset.on = on ? "1" : "";
        return;
      }
      el.classList.toggle("seen", entry.intersectionRatio > 0.15);
      if (entry.intersectionRatio > 0.5) {
        current = entry.target;
        rail.querySelectorAll(".cord a").forEach(function (a) {
          if (a.hash === "#" + current.id) a.setAttribute("aria-current", "true");
          else a.removeAttribute("aria-current");
        });
      }
    });
  }, { threshold: [0, 0.15, 0.5, 0.75] });
  panels.concat(drawings).forEach(function (p) { watcher.observe(p); });

  // Hovering or focusing a card plays its drawing again.
  track.querySelectorAll(".cards li, .steps li").forEach(function (card) {
    var drawing = card.querySelector(".art");
    function again() { replay(drawing); }
    card.addEventListener("pointerenter", again);
    card.addEventListener("focusin", again);
  });
  var five = track.querySelector(".art-five");
  five.addEventListener("pointerenter", function () { replay(five); });

  /* ---------- hero: things that travel ---------- */

  var stage = document.getElementById("stage");
  var flyer = document.getElementById("flyer");
  var said = document.getElementById("said");
  var busy = false;

  function $(id) { return document.getElementById(id); }

  // Centre of an element, in the stage's own coordinates.
  function spot(el) {
    var a = el.getBoundingClientRect();
    var b = stage.getBoundingClientRect();
    return { x: a.left + a.width / 2 - b.left, y: a.top + a.height / 2 - b.top };
  }

  function fly(from, to, kind, html) {
    var a = spot(from);
    var b = spot(to);
    flyer.className = "flyer " + kind;
    flyer.innerHTML = html;
    if (calm.matches || !flyer.animate) return Promise.resolve();
    function at(p, scale, turn) {
      return "translate(" + p.x + "px," + p.y + "px) translate(-50%,-50%) scale(" + scale + ") rotate(" + turn + "deg)";
    }
    var top = { x: (a.x + b.x) / 2, y: Math.min(a.y, b.y) - stage.clientWidth * 0.1 };
    return flyer.animate(
      [
        { transform: at(a, 0.8, 0), opacity: 0 },
        { transform: at(a, 1, 0), opacity: 1, offset: 0.12 },
        { transform: at(top, 1.12, b.x < a.x ? -6 : 6), opacity: 1, offset: 0.55 },
        { transform: at(b, 0.95, 0), opacity: 1, offset: 0.92 },
        { transform: at(b, 0.9, 0), opacity: 0 }
      ],
      { duration: 1100, easing: "cubic-bezier(.45,.05,.3,1)" }
    ).finished;
  }

  function wait(ms) { return new Promise(function (ok) { setTimeout(ok, calm.matches ? 0 : ms); }); }

  var trips = {
    notify: function () {
      stage.classList.remove("got-note", "pushed");
      return wait(150).then(function () {
        stage.classList.add("pushed");
        return wait(550);
      }).then(function () {
        return fly($("phone-push"), $("mac-banner"), "msg", "<i></i><b>Nila</b>");
      }).then(function () {
        stage.classList.add("got-note");
        said.textContent = "A message on the phone appeared on the Mac.";
      });
    },
    copy: function () {
      stage.classList.remove("pasted", "copied");
      return wait(150).then(function () {
        stage.classList.add("copied");
        return wait(500);
      }).then(function () {
        return fly($("mac-text"), $("phone-field"), "clip", "4821, side door");
      }).then(function () {
        stage.classList.add("pasted");
        $("phone-field").firstElementChild.textContent = "4821, side door";
        said.textContent = "Text copied on the Mac was pasted on the phone.";
      });
    },
    drop: function () {
      stage.classList.remove("dropped");
      return wait(200).then(function () {
        return fly($("phone-photo"), $("mac-file"), "pic", '<span class="photo"></span>');
      }).then(function () {
        stage.classList.add("dropped");
        said.textContent = "A photo from the phone landed on the Mac’s desktop.";
      });
    }
  };

  // A press during a trip is remembered and runs next, not dropped.
  var queued = null;
  function send(name) {
    if (busy) { queued = name; return; }
    busy = true;
    trips[name]().then(done, done);
    function done() {
      busy = false;
      var next = queued;
      queued = null;
      if (next) send(next);
    }
  }

  var touched = false;
  document.querySelectorAll("[data-send]").forEach(function (b) {
    b.addEventListener("click", function () { touched = true; send(b.dataset.send); });
  });
  // One run on arrival, so the idea is visible before anyone presses anything.
  setTimeout(function () { if (!touched && current === panels[0]) send("notify"); }, 900);

  // Taglines: type a line, hold it, delete it, type the next. Only while on screen; one still line for reduced motion.
  function typer(h) {
    var lines = JSON.parse(h.dataset.lines);
    var on = h.querySelector(".t-on"), off = h.querySelector(".t-off");
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    var line = 0, shown = lines[0].length, deleting = false, timer = null, visible = false;
    h.classList.add("on");
    var cur = h.querySelector(".t-cur"), box = h.querySelector(".typer-box"), range = document.createRange();
    function draw() {
      var text = lines[line];
      on.textContent = text.slice(0, shown);
      off.textContent = text.slice(shown);
      // Just after the last typed letter, or just before the first letter when nothing is typed.
      var node = shown ? on.firstChild : off.firstChild;
      var at = shown ? shown - 1 : 0;
      range.setStart(node, at);
      range.setEnd(node, at + 1);
      var rects = range.getClientRects(), r = rects[rects.length - 1], b = box.getBoundingClientRect();
      if (!r) return;
      var size = parseFloat(getComputedStyle(h).fontSize);
      cur.style.left = ((shown ? r.right : r.left) - b.left + size * 0.03) + "px";
      cur.style.top = (r.top - b.top + (r.height - size * 0.9) / 2) + "px";
    }
    draw();
    window.addEventListener("resize", draw);
    if (document.fonts) document.fonts.ready.then(draw);
    function tick() {
      timer = null;
      if (!visible) return;
      var text = lines[line], wait;
      if (deleting) {
        shown--;
        if (shown <= 0) { shown = 0; deleting = false; line = (line + 1) % lines.length; wait = 380; }
        else wait = 26;
      } else if (shown < text.length) {
        shown++;
        wait = shown === text.length ? 2600 : 45 + Math.random() * 45;
      } else {
        deleting = true;
        wait = 26;
      }
      h.classList.toggle("typing", deleting || shown < lines[line].length);
      draw();
      timer = setTimeout(tick, wait);
    }
    new IntersectionObserver(function (entries) {
      visible = entries[0].isIntersecting;
      if (visible) draw();
      if (visible && !timer) timer = setTimeout(tick, 2200);
    }).observe(h);
  }
  document.querySelectorAll(".typer").forEach(typer);

  // The mascot winks once on arrival, and again on hover or click. Each wink plays to the end, so leaving early never cuts it.
  var mascot = $("hero-bot");
  function wink() {
    if (mascot.classList.contains("winking")) return;
    mascot.classList.add("winking");
  }
  mascot.querySelector(".bot-tilt").addEventListener("animationend", function (e) { if (e.target === this) mascot.classList.remove("winking"); });
  mascot.addEventListener("mouseenter", wink);
  mascot.addEventListener("click", wink);
  setTimeout(wink, 700);

  /* ---------- connection: Wi-Fi or cable ---------- */

  art.querySelectorAll("button[data-mode]").forEach(function (b) {
    b.addEventListener("click", function () {
      art.dataset.mode = b.dataset.mode;
      art.querySelectorAll("button[data-mode]").forEach(function (o) {
        o.setAttribute("aria-pressed", o === b);
      });
      replay(art);
    });
  });

  /* ---------- questions: one open at a time ---------- */

  var questions = document.querySelectorAll("#faq details");
  questions.forEach(function (d) {
    d.addEventListener("toggle", function () {
      if (d.open) questions.forEach(function (o) { if (o !== d) o.open = false; });
    });
  });

  /* ---------- Space preview ---------- */

  var key = $("space");
  var look = $("look");
  var over = look.querySelector(".over");
  function toggle(open) {
    look.classList.toggle("open", open);
    var shown = look.classList.contains("open");
    key.setAttribute("aria-pressed", shown);
    // The preview is only there for assistive tech while it is open.
    over.setAttribute("aria-hidden", !shown);
  }
  key.addEventListener("click", function () { toggle(); });
  look.addEventListener("click", function () { toggle(); });

  addEventListener("keydown", function (e) {
    if (e.key === "Escape") return toggle(false);
    if (e.target !== document.body || e.metaKey || e.ctrlKey || e.altKey) return;
    // Space only previews while that panel is up, so it still scrolls everywhere else.
    if (e.code === "Space" && !e.repeat && current.id === "preview" && current.classList.contains("seen")) {
      e.preventDefault();
      return toggle();
    }
    var step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
    var next = step && sideways && panels[panels.indexOf(current) + step];
    if (next && rail.getBoundingClientRect().bottom >= innerHeight) {
      e.preventDefault();
      scrollToPanel(next, "smooth");
    }
  });

  measure();
  goTo(location.hash, "auto");
})();
