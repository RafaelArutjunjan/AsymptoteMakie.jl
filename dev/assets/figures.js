// Replaces the image of a figure by the interactive version once it is clicked. Browsers only allow about 16 WebGL views
// at once, so the oldest figures turn into images again.
(function() {
  const LIMIT = 8, active = [];
  document.addEventListener("click", event => {
    const link = event.target.closest && event.target.closest("a.asy-figure");
    if(!link || event.ctrlKey || event.metaKey || event.shiftKey) return; // open in a new tab
    event.preventDefault();
    const box = document.createElement("div"), frame = document.createElement("iframe");
    box.className = link.className;
    box.style.cssText = link.style.cssText;
    frame.src = link.href;
    frame.title = link.querySelector("img").alt;
    box.append(frame);
    link.replaceWith(box);
    active.push([box, link]);
    if(active.length > LIMIT) {
      const [old, image] = active.shift();
      old.replaceWith(image);
    }
  });
})();
