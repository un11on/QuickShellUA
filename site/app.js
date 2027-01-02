(() => {
  "use strict";

  const THEME_KEY = "obriy-theme";

  /* ---------- Theme Toggle ---------- */
  function applyTheme(theme) {
    const resolved = theme === "dark" ? "dark" : "light";
    document.documentElement.setAttribute("data-theme", resolved);
    const btn = document.getElementById("theme-toggle");
    if (btn) {
      btn.setAttribute(
        "aria-label",
        resolved === "dark" ? "Switch to light theme" : "Switch to dark theme"
      );
      btn.setAttribute(
        "title",
        resolved === "dark" ? "Light theme" : "Dark theme"
      );
    }
  }

  function initTheme() {
    const stored = (() => {
      try {
        return localStorage.getItem(THEME_KEY);
      } catch (_) {
        return null;
      }
    })();
    applyTheme(stored === "dark" ? "dark" : "light");

    const btn = document.getElementById("theme-toggle");
    if (btn) {
      btn.addEventListener("click", () => {
        const next =
          document.documentElement.getAttribute("data-theme") === "dark"
            ? "light"
            : "dark";
        applyTheme(next);
        try {
          localStorage.setItem(THEME_KEY, next);
        } catch (_) {}
      });
    }
  }

  /* ---------- Clipboard Helper ---------- */
  const COPY_ICON =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>';
  const CHECK_ICON =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="20 6 9 17 4 12"/></svg>';

  async function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return;
    }
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    document.execCommand("copy");
    document.body.removeChild(ta);
  }

  function flashCopied(btn) {
    clearTimeout(btn._copyTimer);
    btn.classList.add("is-copied");
    btn.innerHTML = CHECK_ICON + "<span>Copied!</span>";
    btn._copyTimer = setTimeout(() => {
      btn.classList.remove("is-copied");
      btn.innerHTML = COPY_ICON + "<span>Copy</span>";
    }, 1800);
  }

  function initCopyButtons() {
    document.querySelectorAll("[data-copy-target]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const target = document.getElementById(btn.dataset.copyTarget);
        if (!target) return;
        const text = target.textContent.trim();
        if (!text) return;
        try {
          await copyText(text);
          flashCopied(btn);
        } catch (_) {}
      });
    });

    document.querySelectorAll(".code-block [data-copy-block]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const pre = btn.closest(".code-block")?.querySelector("pre code");
        if (!pre) return;
        try {
          await copyText(pre.textContent.trimEnd());
          flashCopied(btn);
        } catch (_) {}
      });
    });
  }

  /* ---------- Hero Install Tabs ---------- */
  function initHeroInstall() {
    const tabs = document.querySelectorAll("[data-install-cmd]");
    const codeEl = document.getElementById("hero-install-cmd");
    const promptEl = document.getElementById("hero-install-prompt");
    if (!tabs.length || !codeEl) return;

    tabs.forEach((tab) => {
      tab.addEventListener("click", () => {
        tabs.forEach((t) => {
          const active = t === tab;
          t.classList.toggle("is-active", active);
          t.setAttribute("aria-selected", active ? "true" : "false");
        });
        codeEl.textContent = tab.dataset.installCmd;
        if (promptEl) {
          promptEl.textContent = tab.dataset.installPrompt || "$";
        }
      });
    });
  }

  /* ---------- Docs Compositor Tabs ---------- */
  function initTabGroups() {
    document.querySelectorAll("[data-tab-group]").forEach((group) => {
      const buttons = group.querySelectorAll("[data-tab-for]");
      const panels = group.querySelectorAll("[data-tab-panel]");
      buttons.forEach((btn) => {
        btn.addEventListener("click", () => {
          const id = btn.dataset.tabFor;
          buttons.forEach((b) => {
            const active = b === btn;
            b.classList.toggle("is-active", active);
            b.setAttribute("aria-selected", active ? "true" : "false");
          });
          panels.forEach((p) => {
            p.hidden = p.dataset.tabPanel !== id;
          });
        });
      });
    });
  }

  /* ---------- Screenshots Carousel + Lightbox ---------- */
  function initCarousel() {
    const root = document.getElementById("screenshots-carousel");
    if (!root) return;

    const track = root.querySelector(".carousel-track");
    const slides = Array.from(root.querySelectorAll(".carousel-slide"));
    const dots = Array.from(root.querySelectorAll(".carousel-dot"));
    const prevBtn = root.querySelector(".carousel-arrow--prev");
    const nextBtn = root.querySelector(".carousel-arrow--next");
    const titleEl = document.getElementById("carousel-title");
    const descEl = document.getElementById("carousel-desc");

    const lightbox = document.getElementById("lightbox");
    const lbImg = document.getElementById("lightbox-img");
    const lbCap = document.getElementById("lightbox-caption");
    const lbClose = document.getElementById("lightbox-close");
    const lbPrev = document.getElementById("lightbox-prev");
    const lbNext = document.getElementById("lightbox-next");

    let index = 0;

    function syncLightbox() {
      if (!lightbox || lightbox.hidden) return;
      const slide = slides[index];
      const img = slide.querySelector("img");
      lbImg.src = img.getAttribute("src");
      lbImg.alt = img.getAttribute("alt") || "";
      lbCap.textContent = `${slide.dataset.title} — ${slide.dataset.desc} (${index + 1}/${slides.length})`;
    }

    function go(nextIndex) {
      index = (nextIndex + slides.length) % slides.length;
      track.style.transform = `translate3d(-${index * 100}%, 0, 0)`;
      const active = slides[index];
      if (titleEl) {
        titleEl.textContent = `${active.dataset.title} · ${index + 1} / ${slides.length}`;
      }
      if (descEl) {
        descEl.textContent = active.dataset.desc || "";
      }
      dots.forEach((dot, i) => {
        const isCurrent = i === index;
        dot.classList.toggle("is-active", isCurrent);
        dot.setAttribute("aria-current", isCurrent ? "true" : "false");
      });
      syncLightbox();
    }

    function openLightbox(i) {
      if (!lightbox) return;
      go(i);
      lightbox.hidden = false;
      document.body.style.overflow = "hidden";
      syncLightbox();
      lbClose?.focus();
    }

    function closeLightbox() {
      if (!lightbox || lightbox.hidden) return;
      lightbox.hidden = true;
      document.body.style.overflow = "";
    }

    prevBtn?.addEventListener("click", () => go(index - 1));
    nextBtn?.addEventListener("click", () => go(index + 1));
    dots.forEach((dot, i) => dot.addEventListener("click", () => go(i)));
    slides.forEach((slide, i) => slide.addEventListener("click", () => openLightbox(i)));

    lbClose?.addEventListener("click", closeLightbox);
    lbPrev?.addEventListener("click", (e) => {
      e.stopPropagation();
      go(index - 1);
    });
    lbNext?.addEventListener("click", (e) => {
      e.stopPropagation();
      go(index + 1);
    });
    lightbox?.addEventListener("click", (e) => {
      if (e.target === lightbox) closeLightbox();
    });

    // Touch swipe on carousel stage
    let startX = 0;
    let startY = 0;
    const stage = root.querySelector(".carousel-stage");
    stage?.addEventListener(
      "touchstart",
      (e) => {
        startX = e.touches[0].clientX;
        startY = e.touches[0].clientY;
      },
      { passive: true }
    );
    stage?.addEventListener(
      "touchend",
      (e) => {
        const dx = e.changedTouches[0].clientX - startX;
        const dy = e.changedTouches[0].clientY - startY;
        if (Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy)) {
          go(dx < 0 ? index + 1 : index - 1);
        }
      },
      { passive: true }
    );

    // Keyboard navigation
    document.addEventListener("keydown", (e) => {
      if (e.target && ["INPUT", "TEXTAREA"].includes(e.target.tagName)) return;
      if (lightbox && !lightbox.hidden) {
        if (e.key === "Escape") closeLightbox();
        else if (e.key === "ArrowLeft") go(index - 1);
        else if (e.key === "ArrowRight") go(index + 1);
        return;
      }
      if (e.key === "ArrowLeft") go(index - 1);
      else if (e.key === "ArrowRight") go(index + 1);
    });

    go(0);
  }

  /* ---------- Docs Scrollspy TOC ---------- */
  function initDocsToc() {
    const links = Array.from(document.querySelectorAll(".docs-toc a[href^='#']"));
    if (!links.length) return;

    const pairs = links
      .map((a) => ({
        link: a,
        section: document.getElementById(a.getAttribute("href").slice(1)),
      }))
      .filter((p) => p.section);

    if (!pairs.length) return;

    function updateActive() {
      const y = window.scrollY + 120;
      let current = pairs[0];
      for (const item of pairs) {
        if (item.section.offsetTop <= y) current = item;
      }
      pairs.forEach((p) => p.link.classList.toggle("is-active", p === current));
    }

    window.addEventListener("scroll", updateActive, { passive: true });
    updateActive();
  }

  document.addEventListener("DOMContentLoaded", () => {
    initTheme();
    initCopyButtons();
    initHeroInstall();
    initTabGroups();
    initCarousel();
    initDocsToc();
  });
})();
