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
