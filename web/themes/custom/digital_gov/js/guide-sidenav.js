/**
 * @file
 * Collapses the guide side nav on small screens.
 *
 * On small screens the nav starts closed, so the content comes first. On
 * desktop the nav is always open and the summary is hidden. Re-checks when
 * the viewport crosses the desktop breakpoint.
 */

const DESKTOP_QUERY = "(min-width: 64em)";

function initGuideSidenav(details) {
  if (details.dataset.guideSidenavInit) return;
  details.dataset.guideSidenavInit = "true";

  const mq = window.matchMedia(DESKTOP_QUERY);
  const links = [...details.querySelectorAll("a[href]")];

  // Desktop keeps the server-rendered "#content-start" hash, which jumps to
  // the content header beside the nav. On mobile the nav sits above the
  // content, so link to the top of the collapsed menu (#guide-sidenav) to
  // keep the menu in view.
  links.forEach((link) => {
    link.dataset.desktopHref = link.getAttribute("href");
  });

  const sync = () => {
    if (mq.matches) {
      // Desktop: always visible, links keep the content-start hash.
      details.open = true;
      links.forEach((link) => {
        link.setAttribute("href", link.dataset.desktopHref);
      });
    } else {
      // Mobile: closed until the user opens it, links land on the menu.
      details.open = false;
      links.forEach((link) => {
        const page = link.dataset.desktopHref.split("#")[0];
        link.setAttribute("href", `${page}#guide-sidenav`);
      });
    }
  };

  sync();

  if (mq.addEventListener) {
    mq.addEventListener("change", sync);
  } else {
    mq.addListener(sync);
  }
}

function startGuideSidenav() {
  document
    .querySelectorAll("details[data-guide-sidenav]")
    .forEach(initGuideSidenav);
}

if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", startGuideSidenav);
} else {
  startGuideSidenav();
}
