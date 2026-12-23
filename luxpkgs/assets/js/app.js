// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import { Socket } from "phoenix"
import { LiveSocket } from "phoenix_live_view"
import topbar from "../vendor/topbar"

import Hooks from "./hooks";

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: { _csrf_token: csrfToken },
  hooks: Hooks
})

// Show progress bar on live navigation and form submits
topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" })
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({ detail: reloader }) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if (keyDown === "c") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if (keyDown === "d") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

const copyFeedbackTimers = new WeakMap();

const setCopyFeedback = (source, state) => {
  const feedbackId = source.dataset.copyFeedback;
  const label = feedbackId && document.getElementById(feedbackId);

  if (!label) return;

  if (!label.dataset.defaultLabel) label.dataset.defaultLabel = label.textContent;
  clearTimeout(copyFeedbackTimers.get(label));
  label.dataset.copyState = state;
  label.textContent =
    state === "copied" ? "Copied" : state === "failed" ? "Copy failed" : label.dataset.defaultLabel;

  if (state !== "idle") {
    copyFeedbackTimers.set(
      label,
      setTimeout(() => setCopyFeedback(source, "idle"), 1500)
    );
  }
};

const selectCopySource = (source) => {
  const selection = window.getSelection();
  if (!selection) return;

  const range = document.createRange();
  range.selectNodeContents(source);
  selection.removeAllRanges();
  selection.addRange(range);
};

window.addEventListener("phx:clipcopy", async (event) => {
  const source = event.target;

  try {
    await navigator.clipboard.writeText(source.textContent);
    setCopyFeedback(source, "copied");
  } catch {
    selectCopySource(source);
    setCopyFeedback(source, "failed");
  }
});

window.addEventListener("phx:scroll-to", (event) => {
  const el = document.getElementById(event.detail.id);
  if (!el) return;
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  el.scrollIntoView({ behavior: reduce ? "auto" : "smooth", block: "start" });
});

// Loading transitions
window.addEventListener("phx:page-loading-start", info => {
  if (info.detail.kind == "redirect") {
    const main = document.querySelector("main");
    main.classList.add("phx-page-loading");
  }
})

window.addEventListener("phx:page-loading-stop", info => {
  const main = document.querySelector("main");
  main.classList.remove("phx-page-loading");
});