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

const CountdownToast = {
  mounted() {
    this.event = this.el.dataset.dismissEvent;
    this.key = this.el.dataset.flashKey;
    this.duration = Number(this.el.dataset.dismissAfter || 8000);
    this.remaining = this.duration;
    this.startedAt = null;
    this.timer = null;
    this.leaveTimer = null;
    this.text = this.el.textContent;

    this.start = () => {
      if (!this.event || this.timer || this.remaining <= 0) return;
      this.startedAt = Date.now();
      this.timer = setTimeout(() => this.dismiss(), this.remaining);
    };

    this.pause = () => {
      if (!this.timer) return;
      clearTimeout(this.timer);
      this.timer = null;
      this.remaining = Math.max(0, this.remaining - (Date.now() - this.startedAt));
      this.el.classList.add("flash-paused");
    };

    this.resume = () => {
      if (this.timer || this.remaining <= 0) return;
      this.el.classList.remove("flash-paused");
      this.start();
    };

    this.dismiss = () => {
      this.timer = null;
      this.el.classList.add("flash-leaving");
      this.leaveTimer = setTimeout(() => {
        if (!this.el.isConnected) return;

        if (this.event === "lv:clear-flash") {
          this.pushEvent("lv:clear-flash", { key: this.key });
        } else {
          this.pushEvent(this.event, {});
        }
      }, 180);
    };

    this.onEnter = () => this.pause();
    this.onLeave = () => this.resume();
    this.onFocusIn = () => this.pause();
    this.onFocusOut = (event) => {
      if (!this.el.contains(event.relatedTarget)) this.resume();
    };
    this.onVisibility = () => {
      if (document.hidden) {
        this.pause();
      } else {
        this.resume();
      }
    };

    this.el.addEventListener("mouseenter", this.onEnter);
    this.el.addEventListener("mouseleave", this.onLeave);
    this.el.addEventListener("focusin", this.onFocusIn);
    this.el.addEventListener("focusout", this.onFocusOut);
    document.addEventListener("visibilitychange", this.onVisibility);

    if (document.hidden) {
      this.el.classList.add("flash-paused");
    } else {
      this.start();
    }
  },

  updated() {
    const text = this.el.textContent;
    if (text === this.text) return;

    this.text = text;
    this.remaining = this.duration;
    this.el.classList.remove("flash-paused", "flash-leaving");
    clearTimeout(this.timer);
    this.timer = null;
    if (!document.hidden) this.start();
  },

  destroyed() {
    clearTimeout(this.timer);
    clearTimeout(this.leaveTimer);
    this.el.removeEventListener("mouseenter", this.onEnter);
    this.el.removeEventListener("mouseleave", this.onLeave);
    this.el.removeEventListener("focusin", this.onFocusIn);
    this.el.removeEventListener("focusout", this.onFocusOut);
    document.removeEventListener("visibilitychange", this.onVisibility);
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
  CountdownToast: CountdownToast,
  UndoToast: UndoToast,
  ResponsiveDetails: ResponsiveDetails,
}
