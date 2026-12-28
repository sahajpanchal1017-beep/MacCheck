const links = document.querySelectorAll(".learn nav a");
const sections = [...links].map((link) => document.querySelector(link.getAttribute("href")));

const observer = new IntersectionObserver(
  (entries) => {
    const visible = entries
      .filter((entry) => entry.isIntersecting)
      .sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0];
    if (!visible) return;
    links.forEach((link) => {
      link.classList.toggle("active", link.getAttribute("href") === `#${visible.target.id}`);
    });
  },
  { rootMargin: "-30% 0px -55% 0px", threshold: [0.2, 0.5, 0.8] }
);

sections.forEach((section) => {
  if (section) observer.observe(section);
});

(function setupScrollReveal() {
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const headings = document.querySelectorAll("#features h2, #download h2");
  const featureCards = [...document.querySelectorAll("#features .card")];
  const learnBlocks = [...document.querySelectorAll(".learn-block")];
  const downloadCards = [...document.querySelectorAll("#download .card")];
  const items = [...headings, ...featureCards, ...learnBlocks, ...downloadCards];

  items.forEach((item) => item.classList.add("reveal"));

  function rowDelay(item, group) {
    const top = item.offsetTop;
    const row = group.filter((entry) => Math.abs(entry.offsetTop - top) < 8);
    return Math.max(0, row.indexOf(item)) * 80;
  }

  featureCards.forEach((card) => {
    card.style.setProperty("--reveal-delay", rowDelay(card, featureCards) + "ms");
  });
  downloadCards.forEach((card) => {
    card.style.setProperty("--reveal-delay", rowDelay(card, downloadCards) + "ms");
  });

  function show(item) {
    item.classList.add("is-visible");
  }

  function showAll() {
    items.forEach(show);
  }

  function revealHashTarget() {
    const id = decodeURIComponent((location.hash || "").replace(/^#/, ""));
    if (!id) return;
    const target = document.getElementById(id);
    if (!target) return;
    if (target.classList.contains("reveal")) show(target);
    target.querySelectorAll(".reveal").forEach(show);
  }

  if (reduceMotion.matches) {
    showAll();
    return;
  }

  document.documentElement.classList.add("reveal-ready");
  revealHashTarget();

  const revealObserver = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (!entry.isIntersecting) return;
        show(entry.target);
        revealObserver.unobserve(entry.target);
      });
    },
    { rootMargin: "0px 0px -8% 0px", threshold: 0.12 }
  );

  items.forEach((item) => {
    if (!item.classList.contains("is-visible")) revealObserver.observe(item);
  });

  window.addEventListener("hashchange", revealHashTarget);
  document.querySelectorAll('a[href^="#"]').forEach((link) => {
    link.addEventListener("click", () => {
      const id = link.getAttribute("href").slice(1);
      const target = document.getElementById(id);
      if (!target) return;
      if (target.classList.contains("reveal")) show(target);
      target.querySelectorAll(".reveal").forEach(show);
    });
  });

  reduceMotion.addEventListener("change", () => {
    if (!reduceMotion.matches) return;
    showAll();
    document.documentElement.classList.remove("reveal-ready");
  });
})();
