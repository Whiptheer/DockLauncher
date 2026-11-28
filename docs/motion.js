const motionPreference = window.matchMedia("(prefers-reduced-motion: reduce)");

if (!motionPreference.matches && "IntersectionObserver" in window) {
  const revealTargets = document.querySelectorAll(
    ".section-heading, .feature-card, .shortcut-list, .install-card, .permissions-note, .closing-content",
  );
  const revealObserver = new IntersectionObserver((entries, observer) => {
    entries.forEach((entry) => {
      if (entry.isIntersecting) {
        entry.target.classList.add("is-visible");
        observer.unobserve(entry.target);
      }
    });
  }, { threshold: 0.12, rootMargin: "0px 0px -24px 0px" });

  revealTargets.forEach((target) => {
    target.classList.add("reveal-on-scroll");
    revealObserver.observe(target);
  });
}

const parallaxPreference = window.matchMedia(
  "(min-width: 861px) and (hover: hover) and (pointer: fine)",
);

if (!motionPreference.matches && parallaxPreference.matches) {
  const heroArt = document.querySelector(".hero-art");
  const parallaxTargets = [
    { element: heroArt.querySelector(".shortcut-float-top"), strength: 4 },
    { element: heroArt.querySelector(".product-icon"), strength: 2 },
    { element: heroArt.querySelector(".shortcut-float-bottom"), strength: 4 },
  ];

  let pointerPosition;
  let pointerFrame;

  heroArt.addEventListener("pointermove", (event) => {
    pointerPosition = { x: event.clientX, y: event.clientY };
    if (pointerFrame) return;

    pointerFrame = requestAnimationFrame(() => {
      pointerFrame = null;
      const bounds = heroArt.getBoundingClientRect();
      const x = (pointerPosition.x - bounds.left) / bounds.width - 0.5;
      const y = (pointerPosition.y - bounds.top) / bounds.height - 0.5;

      parallaxTargets.forEach(({ element, strength }) => {
        element.style.setProperty("--pointer-x", `${(x * strength).toFixed(1)}px`);
        element.style.setProperty("--pointer-y", `${(y * strength).toFixed(1)}px`);
      });
    });
  });

  heroArt.addEventListener("pointerleave", () => {
    if (pointerFrame) cancelAnimationFrame(pointerFrame);
    pointerFrame = null;
    pointerPosition = null;
    parallaxTargets.forEach(({ element }) => {
      element.style.removeProperty("--pointer-x");
      element.style.removeProperty("--pointer-y");
    });
  });
}

const pageProgressBar = document.querySelector(".page-progress-bar");
const backToTop = document.querySelector("#back-to-top");
let scrollUpdateFrame;

function updateScrollControls() {
  scrollUpdateFrame = null;
  const maxScroll = document.documentElement.scrollHeight - window.innerHeight;
  const progress = maxScroll > 0 ? Math.min(1, Math.max(0, window.scrollY / maxScroll)) : 0;
  pageProgressBar.style.transform = `scaleX(${progress})`;

  const shouldShowBackToTop = window.scrollY > 420;
  if (!shouldShowBackToTop && document.activeElement === backToTop) return;
  backToTop.hidden = !shouldShowBackToTop;
  backToTop.setAttribute("aria-hidden", String(!shouldShowBackToTop));
  backToTop.tabIndex = shouldShowBackToTop ? 0 : -1;
}

function scheduleScrollUpdate() {
  if (!scrollUpdateFrame) scrollUpdateFrame = requestAnimationFrame(updateScrollControls);
}

window.addEventListener("scroll", scheduleScrollUpdate, { passive: true });
window.addEventListener("resize", scheduleScrollUpdate);
backToTop.addEventListener("blur", scheduleScrollUpdate);
updateScrollControls();
