import Typed from "typed.js";

const CharacterCounter = {
  mounted() {
    const target = document.getElementById(this.el.dataset.counterTarget);
    if (!target) return;

    this.update = () => {
      target.textContent = `${this.el.value.length}/${this.el.dataset.counterMax}`;
      // If the input is higher than the max, we want to change the color of the counter to red. This is done with a CSS class.
      if (this.el.value.length > this.el.dataset.counterMax) {
        target.classList.add("text-error");
      } else {
        target.classList.remove("text-error");
      }
    };
    this.el.addEventListener("input", this.update);
    this.update();
  },
  updated() {
    this.update?.();
  },
  destroyed() {
    this.el.removeEventListener("input", this.update);
  },
};

const Typewriter = {
  mounted() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      this.el.textContent = "reliable";
      return;
    }
    this.typed = new Typed(this.el, {
      strings: ["modern", "fast", "reliable", "secure"],
      typeSpeed: 100,
      backSpeed: 50,
      loop: true,
    });
  },
  destroyed() {
    this.typed?.destroy();
  }
};

const ReleaseNavigation = {
  mounted() {
    this.handler = (event) => {
      if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;

      const active = document.activeElement;
      const tag = active?.tagName;
      if (["INPUT", "TEXTAREA", "SELECT"].includes(tag) || active?.isContentEditable) return;

      event.preventDefault();
      this.pushEvent("navigate_release", {
        direction: event.key === "ArrowLeft" ? "prev" : "next",
      });
    };

    window.addEventListener("keydown", this.handler);
  },
  destroyed() {
    window.removeEventListener("keydown", this.handler);
  },
};

const Dialog = {
  mounted() {
    this.reset();
    this.el.addEventListener("close", () => this.reset());
    this.handleEvent("close_dialog", ({ id }) => {
      if (id === this.el.id) this.el.close();
    });
  },
  reset() {
    this.el.querySelector(".modal-box form")?.reset();
  },
};

// Keeps a connection pill honest when the socket drops after first paint.
const ConnectionStatus = {
  mounted() {
    this.update();
  },
  disconnected() {
    this.update();
  },
  reconnected() {
    this.update();
  },
  update() {
    if (!this.liveSocket) return;
    this.el.dataset.status = this.liveSocket.isConnected() ? "live" : "offline";
  },
};

const ResponsiveDetails = {
  mounted() {
    this.mq = window.matchMedia("(min-width: 768px)");
    this.sync = () => {
      if (this.mq.matches) this.el.open = true;
    };
    this.sync();
    this.mq.addEventListener("change", this.sync);
  },
  destroyed() {
    this.mq.removeEventListener("change", this.sync);
  },
};

const UndoToast = {
  mounted() {
    this.startTimer();
  },
  updated() {
    this.startTimer();
  },
  destroyed() {
    clearTimeout(this.timer);
  },
  startTimer() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.pushEvent("dismiss_undo", {}), 8000);
  },
};

export default Hooks = {
  Typewriter: Typewriter,
  CharacterCounter: CharacterCounter,
  Dialog: Dialog,
  ReleaseNavigation: ReleaseNavigation,
  ConnectionStatus: ConnectionStatus,
  UndoToast: UndoToast,
  ResponsiveDetails: ResponsiveDetails,
}
