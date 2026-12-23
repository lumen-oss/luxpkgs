import Graph from "graphology";
import Sigma from "sigma";
import { pathCurved, sdfCircle } from "sigma/rendering";
import { getCorrectionRatio } from "sigma/utils";

const makeColor = (r, g, b) => ({
  r,
  g,
  b,
  css: "rgb(" + r + ", " + g + ", " + b + ")",
  alpha: (alpha) => "rgba(" + r + ", " + g + ", " + b + ", " + alpha + ")",
});

const mixColors = (foreground, background, ratio) =>
  makeColor(
    Math.round(foreground.r * ratio + background.r * (1 - ratio)),
    Math.round(foreground.g * ratio + background.g * (1 - ratio)),
    Math.round(foreground.b * ratio + background.b * (1 - ratio))
  );

const resolveThemeColors = () => {
  const styles = getComputedStyle(document.documentElement);
  const canvas = document.createElement("canvas");
  canvas.width = 1;
  canvas.height = 1;
  const context = canvas.getContext("2d", { willReadFrequently: true });

  const resolveColor = (variableName) => {
    const raw = styles.getPropertyValue(variableName).trim();
    if (!raw) return makeColor(0, 0, 0);
    context.clearRect(0, 0, 1, 1);
    context.fillStyle = "#000000";
    context.fillStyle = raw;
    context.fillRect(0, 0, 1, 1);
    const [red, green, blue] = context.getImageData(0, 0, 1, 1).data;
    return makeColor(red, green, blue);
  };

  const colors = {
    primary: resolveColor("--color-primary"),
    secondary: resolveColor("--color-secondary"),
    warning: resolveColor("--color-warning"),
    base100: resolveColor("--color-base-100"),
    base200: resolveColor("--color-base-200"),
    base300: resolveColor("--color-base-300"),
    baseContent: resolveColor("--color-base-content"),
  };

  colors.missingFill = mixColors(colors.warning, colors.base100, 0.14);
  return colors;
};

const createCubicBezier = (x1, y1, x2, y2) => {
  const coefficientA = (a, b) => 1 - 3 * b + 3 * a;
  const coefficientB = (a, b) => 3 * b - 6 * a;
  const coefficientC = (a) => 3 * a;
  const calculate = (t, a, b) =>
    ((coefficientA(a, b) * t + coefficientB(a, b)) * t + coefficientC(a)) * t;
  const slope = (t, a, b) =>
    3 * coefficientA(a, b) * t * t + 2 * coefficientB(a, b) * t + coefficientC(a);

  return (t) => {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    let parameter = t;
    for (let index = 0; index < 5; index += 1) {
      const difference = calculate(parameter, x1, x2) - t;
      const derivative = slope(parameter, x1, x2);
      if (Math.abs(difference) < 0.00001 || derivative === 0) break;
      parameter -= difference / derivative;
      parameter = Math.max(0, Math.min(1, parameter));
    }
    return calculate(parameter, y1, y2);
  };
};

const GRAPH_EASING = createCubicBezier(0.22, 1, 0.36, 1);
const GRAPH_DURATION = 240;

const supportsWebGL2 = () => {
  try {
    const canvas = document.createElement("canvas");
    const context = canvas.getContext("webgl2");
    if (!context) return false;
    const loseContext = context.getExtension("WEBGL_lose_context");
    if (loseContext) loseContext.loseContext();
    return true;
  } catch (_error) {
    return false;
  }
};

const dendrogramPath = () => ({
  name: "dendrogram",
  segments: 18,
  uniforms: [],
  attributes: [],
  glsl: `
vec2 path_dendrogram_position(float t, vec2 source, vec2 target) {
  float dy = target.y - source.y;
  float offset = abs(dy) * 0.5;
  float direction = dy >= 0.0 ? 1.0 : -1.0;
  vec2 c1 = vec2(source.x, source.y + direction * offset);
  vec2 c2 = vec2(target.x, target.y - direction * offset);
  float u = 1.0 - t;
  return u * u * u * source + 3.0 * u * u * t * c1 + 3.0 * u * t * t * c2 + t * t * t * target;
}
vec2 path_dendrogram_derivative(float t, vec2 source, vec2 target) {
  float dy = target.y - source.y;
  float offset = abs(dy) * 0.5;
  float direction = dy >= 0.0 ? 1.0 : -1.0;
  vec2 c1 = vec2(source.x, source.y + direction * offset);
  vec2 c2 = vec2(target.x, target.y - direction * offset);
  float u = 1.0 - t;
  return 3.0 * u * u * (c1 - source) + 6.0 * u * t * (c2 - c1) + 3.0 * t * t * (target - c2);
}
float path_dendrogram_length(vec2 source, vec2 target) {
  float total = 0.0;
  vec2 previous = source;
  for (int index = 1; index <= 12; index++) {
    float t = float(index) / 12.0;
    vec2 current = path_dendrogram_position(t, source, target);
    total += length(current - previous);
    previous = current;
  }
  return total;
}
`,
});

const punctuationLayer = () => ({
  name: "punctuation",
  uniforms: [],
  attributes: [
    {
      name: "fillColor",
      size: 4,
      type: WebGL2RenderingContext.UNSIGNED_BYTE,
      normalized: true,
      source: "graphFill",
    },
    {
      name: "ringColor",
      size: 4,
      type: WebGL2RenderingContext.UNSIGNED_BYTE,
      normalized: true,
      source: "graphRing",
    },
    {
      name: "ringPattern",
      size: 1,
      type: WebGL2RenderingContext.FLOAT,
      source: "graphPattern",
      defaultValue: 0,
    },
    {
      name: "ringWeight",
      size: 1,
      type: WebGL2RenderingContext.FLOAT,
      source: "graphRingWeight",
      defaultValue: 1,
    },
  ],
  glsl: `
vec4 layer_punctuation(vec4 v_fillColor, vec4 v_ringColor, float v_ringPattern, float v_ringWeight) {
  vec4 color = v_fillColor;
  float aa = context.aaWidth;
  float ringThickness = max(1.45 * context.pixelToUV, 0.035 * context.shapeSize) * max(v_ringWeight, 0.5);
  float ringInner = smoothstep(-ringThickness - aa, -ringThickness + aa, context.sdf);
  float pattern = 1.0;
  if (v_ringPattern > 0.5 && v_ringPattern < 1.5) {
    float angle = atan(context.uv.y, context.uv.x);
    float cells = 26.0;
    float phase = fract((angle + 3.14159265) * cells / 6.2831853);
    pattern = 1.0 - smoothstep(0.42, 0.58, phase);
  } else if (v_ringPattern >= 1.5) {
    float angle = atan(context.uv.y, context.uv.x);
    float cells = 34.0;
    float sector = 6.2831853 / cells;
    float local = mod(angle + 3.14159265 + sector * 0.5, sector) - sector * 0.5;
    float radius = max(context.shapeHalfSize - ringThickness * 0.5, 0.0001);
    float radial = context.sdf + ringThickness * 0.5;
    float dotRadius = ringThickness * 0.72;
    float distanceToDot = length(vec2(radial, local * radius));
    pattern = 1.0 - smoothstep(dotRadius - aa, dotRadius + aa, distanceToDot);
  }
  vec4 ring = v_ringColor;
  ring.a *= ringInner * pattern;
  return blendOver(color, ring);
}
`,
  });

const packageEdgeLayer = () => ({
  name: "packageEdge",
  uniforms: [],
  attributes: [
    {
      name: "edgeDashed",
      size: 1,
      type: WebGL2RenderingContext.FLOAT,
      source: "graphDashed",
      defaultValue: 0,
    },
  ],
  glsl: `
vec4 layer_packageEdge(EdgeContext ctx) {
  if (v_edgeDashed < 0.5) {
    return v_color;
  }
  float pixelToWorld = u_correctionRatio / max(u_sizeRatio, 0.0001);
  float dashLength = 3.2 * pixelToWorld;
  float gapLength = 2.8 * pixelToWorld;
  float period = dashLength + gapLength;
  float position = mod(ctx.distanceFromSource, period);
  float signedDistance = min(position, dashLength - position);
  float dashAlpha = smoothstep(-ctx.aaWidth, ctx.aaWidth, signedDistance);
  return vec4(v_color.rgb, v_color.a * dashAlpha);
}
`,
});

const PackageGraph = {
  mounted() {
    this.panel = this.el.closest("[data-graph-panel]");
    this.canvas = this.el.querySelector("#package-graph-canvas");
    this.tooltip = this.el.querySelector("[data-tooltip]");
    this.fallback = this.panel ? this.panel.querySelector("[data-graph-fallback]") : null;
    this.searchInput = this.panel ? this.panel.querySelector("[data-graph-search]") : null;
    this.fitButton = this.panel ? this.panel.querySelector("[data-graph-fit]") : null;
    this.payloadText = this.el.dataset.graphPayload || "";
    this.colors = resolveThemeColors();
    this.reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
    this.compact = window.matchMedia("(max-width: 640px)");
    this.darkScheme = window.matchMedia("(prefers-color-scheme: dark)");

    this.searchHandler = () => this.handleSearchInput();
    this.searchKeyHandler = (event) => this.handleSearchKey(event);
    this.slashHandler = (event) => this.handleSlash(event);
    this.fitHandler = () => this.fitGraph();
    this.themeEventHandler = () => window.requestAnimationFrame(() => this.refreshTheme());
    this.schemeHandler = () => this.refreshTheme();
    this.compactHandler = () => this.refreshStyles();
    this.resizeHandler = () => {
      this.renderer?.resize();
      this.refreshStyles();
    };

    if (this.searchInput) {
      this.searchInput.addEventListener("input", this.searchHandler);
      this.searchInput.addEventListener("keydown", this.searchKeyHandler);
    }
    if (this.fitButton) this.fitButton.addEventListener("click", this.fitHandler);
    window.addEventListener("keydown", this.slashHandler);
    window.addEventListener("phx:set-theme", this.themeEventHandler);
    window.addEventListener("resize", this.resizeHandler);
    this.reducedMotion.addEventListener?.("change", this.schemeHandler);
    this.darkScheme.addEventListener?.("change", this.schemeHandler);
    this.compact.addEventListener?.("change", this.compactHandler);

    this.themeObserver = new MutationObserver(() => this.refreshTheme());
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme"],
    });

    this.startRenderer();
  },

  updated() {
    const payloadText = this.el.dataset.graphPayload || "";
    if (payloadText !== this.payloadText) {
      this.payloadText = payloadText;
      this.teardownRenderer();
      this.startRenderer();
    }
  },

  destroyed() {
    this.teardownRenderer();
    if (this.searchInput) {
      this.searchInput.removeEventListener("input", this.searchHandler);
      this.searchInput.removeEventListener("keydown", this.searchKeyHandler);
    }
    if (this.fitButton) this.fitButton.removeEventListener("click", this.fitHandler);
    window.removeEventListener("keydown", this.slashHandler);
    window.removeEventListener("phx:set-theme", this.themeEventHandler);
    window.removeEventListener("resize", this.resizeHandler);
    this.reducedMotion.removeEventListener?.("change", this.schemeHandler);
    this.darkScheme.removeEventListener?.("change", this.schemeHandler);
    this.compact.removeEventListener?.("change", this.compactHandler);
    this.themeObserver?.disconnect();
  },

  startRenderer() {
    if (!this.canvas || !this.payloadText) return;
    if (!supportsWebGL2()) {
      this.showFallback();
      return;
    }

    let payload;
    try {
      payload = JSON.parse(this.payloadText);
    } catch (_error) {
      this.showFallback();
      return;
    }

    this.payload = payload;
    this.rootId = payload.root_id;
    this.selectedId = this.rootId;
    this.bestMatch = null;
    this.hoveredNode = null;
    this.nodeById = new Map((payload.nodes || []).map((node) => [node.id, node]));

    const graph = new Graph({ type: "directed", multi: false });
    for (const node of payload.nodes || []) {
      graph.addNode(node.id, {
        x: node.x,
        y: -node.y,
        size: Math.max(node.radius || 8, 2.5),
        label: node.label,
        kind: node.kind,
        package: node.package,
        version: node.version,
        summary: node.summary,
        constraint: node.constraint,
        missing: Boolean(node.missing),
        parent_id: node.parent_id || null,
        depth: node.depth || 0,
        meta: node.meta || {},
      });
    }

    for (const edge of payload.edges || []) {
      if (!graph.hasNode(edge.from) || !graph.hasNode(edge.to)) continue;
      const key = edge.from + "->" + edge.to;
      if (graph.hasEdge(key)) continue;
      const fromDepth = graph.getNodeAttribute(edge.from, "depth");
      const toDepth = graph.getNodeAttribute(edge.to, "depth");
      graph.addEdgeWithKey(key, edge.from, edge.to, {
        kind: edge.kind,
        constraint: edge.constraint,
        isCross: Math.abs(fromDepth - toDepth) < 0.5,
      });
    }

    this.graph = graph;
    this.colors = resolveThemeColors();

    try {
      this.renderer = new Sigma(graph, this.canvas, {
        settings: {
          renderEdgeLabels: false,
          enableEdgeEvents: false,
          enableCameraRotation: false,
          enableCameraMouseRotation: false,
          minEdgeThickness: 1,
          itemSizesReference: "screen",
          labelDensity: 1,
          labelRenderedSizeThreshold: 6,
          stagePadding: 24,
        },
        customNodeState: { selected: false, activePath: false, dimmed: false },
        customEdgeState: { activePath: false, preview: false, dimmed: false },
        primitives: {
          nodes: {
            shapes: [sdfCircle()],
            layers: [punctuationLayer()],
            variables: {
              graphFill: { type: "color", default: "#ffffff" },
              graphRing: { type: "color", default: "transparent" },
              graphPattern: { type: "number", default: 0 },
              graphRingWeight: { type: "number", default: 1 },
            },
          },
          edges: {
            paths: [dendrogramPath(), pathCurved({ segments: 16 })],
            extremities: [],
            layers: [packageEdgeLayer()],
            variables: {
              graphDashed: { type: "number", default: 0 },
            },
            defaultHead: "none",
            defaultTail: "none",
          },
        },
        styles: this.buildStyles(),
      });
    } catch (_error) {
      this.teardownRenderer();
      this.showFallback();
      return;
    }

    this.renderer.on("enterNode", ({ node, event }) => {
      this.hoveredNode = node;
      this.setHoverPreview(node);
      this.showTooltip(node, event);
    });
    this.renderer.on("leaveNode", () => {
      this.hoveredNode = null;
      this.setHoverPreview(null);
      this.hideTooltip();
    });
    this.renderer.on("clickNode", ({ node }) => this.selectNode(node, { frame: false }));

    this.el.hidden = false;
    if (this.fallback) this.fallback.hidden = true;
    if (this.searchInput) this.searchInput.disabled = false;
    if (this.fitButton) this.fitButton.disabled = false;

    this.applyNodeStates();
    this.updateInspector(this.rootId);
    this.renderer.getCamera().setState({ x: 0.5, y: 0.5, ratio: 1, angle: 0 });
    window.requestAnimationFrame(() => {
      if (!this.renderer) return;
      this.renderer.resize();
      this.renderer.refresh({ skipIndexation: true });
    });
  },

  teardownRenderer() {
    this.hideTooltip();
    if (this.renderer) {
      try {
        this.renderer.kill();
      } catch (_error) {
      }
      this.renderer = null;
    }
    this.graph = null;
  },

  showFallback() {
    this.el.hidden = true;
    if (this.fallback) this.fallback.hidden = false;
    if (this.searchInput) this.searchInput.disabled = true;
    if (this.fitButton) this.fitButton.disabled = true;
  },

  refreshTheme() {
    if (!this.renderer) return;
    this.colors = resolveThemeColors();
    this.refreshStyles();
    this.hideTooltip();
  },

  refreshStyles() {
    if (!this.renderer) return;
    this.renderer.setStyles(this.buildStyles());
    this.renderer.refresh({ skipIndexation: true });
  },

  buildStyles() {
    const colors = this.colors;
    const isCompact = () => this.compact.matches;
    const roleColor = (kind) => {
      if (kind === "build") return colors.secondary;
      if (kind === "missing") return colors.warning;
      return colors.primary;
    };
    const fillColor = (attrs, state) => {
      if (state.selected) return roleColor(attrs.kind).css;
      if (attrs.kind === "root") return colors.primary.css;
      if (attrs.kind === "missing") return colors.missingFill.css;
      return colors.base100.css;
    };
    const ringColor = (attrs, state) => {
      if (state.selected || attrs.kind === "root") return "transparent";
      if (attrs.kind === "build") return colors.secondary.css;
      if (attrs.kind === "missing") return colors.warning.css;
      return colors.primary.css;
    };
    const ringPattern = (attrs, state) => {
      if (state.selected || attrs.kind === "root") return 0;
      if (attrs.kind === "build") return 1;
      if (attrs.kind === "missing") return 2;
      return 0;
    };
    const labelVisibility = (attrs, state) => {
      if (state.selected || state.isHovered) return "visible";
      if (state.dimmed) return "hidden";
      if (attrs.kind === "root") return "visible";
      if (isCompact()) return "hidden";
      return "auto";
    };

    return {
      nodes: [
        {
          x: { attribute: "x" },
          y: { attribute: "y" },
          size: { attribute: "size" },
          shape: "circle",
          label: { attribute: "label" },
          labelColor: (attrs, state) =>
            attrs.kind === "root" || state.selected
              ? colors.baseContent.alpha(0.95)
              : colors.baseContent.alpha(0.82),
          labelSize: (attrs, state) => (attrs.kind === "root" || state.selected ? 13.5 : 12.5),
          labelFont: "Nunito Variable, ui-sans-serif, system-ui, sans-serif",
          labelPosition: "below",
          labelVisibility: labelVisibility,
          graphFill: fillColor,
          graphRing: ringColor,
          graphPattern: ringPattern,
          graphRingWeight: (attrs, state) => (state.isHovered ? 1.8 : 1),
          opacity: (attrs, state) => (state.dimmed ? 0.42 : 1),
          cursor: "pointer",
        },
      ],
      edges: [
        {
          path: (attrs) => (attrs.isCross ? "curved" : "dendrogram"),
          curvature: 0.16,
          size: 1,
          color: colors.baseContent.css,
          opacity: (attrs) => (attrs.kind === "build" ? 0.15 : 0.18),
          graphDashed: (attrs) => (attrs.kind === "build" ? 1 : 0),
          visibility: "visible",
        },
        {
          whenState: "dimmed",
          then: { opacity: 0.08 },
        },
        {
          whenState: "preview",
          then: { color: colors.primary.css, opacity: 0.38, size: 1.25 },
        },
        {
          whenState: "activePath",
          then: { color: colors.primary.css, opacity: 0.58, size: 1.45 },
        },
      ],
    };
  },

  applyNodeStates() {
    if (!this.renderer || !this.graph) return;
    const hasFocus = this.selectedId && this.selectedId !== this.rootId;
    const pathNodes = new Set();
    const pathEdges = new Set();

    if (hasFocus) {
      let cursor = this.selectedId;
      while (cursor) {
        pathNodes.add(cursor);
        const parent = this.graph.getNodeAttribute(cursor, "parent_id");
        if (!parent) break;
        if (this.graph.hasEdge(cursor + "->" + parent)) {
          pathEdges.add(cursor + "->" + parent);
        } else if (this.graph.hasEdge(parent + "->" + cursor)) {
          pathEdges.add(parent + "->" + cursor);
        }
        cursor = parent;
      }
    }

    this.graph.forEachNode((node) => {
      this.renderer.setNodeState(node, {
        selected: node === this.selectedId,
        activePath: hasFocus && pathNodes.has(node),
        dimmed: hasFocus && !pathNodes.has(node),
      });
    });

    this.graph.forEachEdge((edge, _attrs, source, target) => {
      const key = source + "->" + target;
      const active = hasFocus && pathEdges.has(key);
      this.renderer.setEdgeState(edge, {
        activePath: active,
        dimmed: hasFocus && !active,
      });
    });

    this.renderer.refresh({ skipIndexation: true });
  },

  setHoverPreview(nodeId) {
    if (!this.renderer || !this.graph) return;
    const incident = new Set(nodeId ? this.graph.edges(nodeId) : []);
    this.graph.forEachEdge((edge) => {
      this.renderer.setEdgeState(edge, { preview: incident.has(edge) });
    });
    this.renderer.refresh({ skipIndexation: true });
  },

  selectNode(nodeId, options = {}) {
    if (!this.renderer || !this.graph || !nodeId) return;
    this.selectedId = nodeId;
    this.applyNodeStates();
    this.updateInspector(nodeId);
    if (options.frame) {
      if (nodeId === this.rootId) {
        this.fitHome(true);
      } else {
        const pathNodes = [];
        let cursor = nodeId;
        while (cursor) {
          pathNodes.push(cursor);
          const parent = this.graph.getNodeAttribute(cursor, "parent_id");
          if (!parent) break;
          cursor = parent;
        }
        this.frameNodes(pathNodes, true);
      }
    }
  },

  fitHome(animate) {
    this.animateCamera({ x: 0.5, y: 0.5, ratio: 1, angle: 0 }, animate);
    if (this.selectedId !== this.rootId) {
      this.selectedId = this.rootId;
      this.applyNodeStates();
      this.updateInspector(this.rootId);
    }
  },

  fitGraph() {
    if (!this.renderer) return;
    if (this.searchInput) this.searchInput.value = "";
    this.bestMatch = null;
    this.fitHome(true);
  },

  animateCamera(state, animate) {
    if (!this.renderer) return;
    const camera = this.renderer.getCamera();
    if (animate && !this.reducedMotion.matches) {
      camera.animate(state, { duration: GRAPH_DURATION, easing: GRAPH_EASING }).catch(() => {});
    } else {
      camera.cancelAnimation();
      camera.setState(state);
    }
  },

  frameNodes(nodeIds, animate) {
    if (!this.renderer || !this.graph || !nodeIds.length) return;
    let graphMinX = Infinity;
    let graphMaxX = -Infinity;
    let graphMinY = Infinity;
    let graphMaxY = -Infinity;
    let framedMinX = Infinity;
    let framedMaxX = -Infinity;
    let framedMinY = Infinity;
    let framedMaxY = -Infinity;

    for (const nodeId of nodeIds) {
      if (!this.graph.hasNode(nodeId)) continue;
      const attrs = this.graph.getNodeAttributes(nodeId);
      const display = this.renderer.getNodeDisplayData(nodeId);
      if (!display) continue;
      const radius = attrs.size / 2;
      graphMinX = Math.min(graphMinX, attrs.x - radius);
      graphMaxX = Math.max(graphMaxX, attrs.x + radius);
      graphMinY = Math.min(graphMinY, attrs.y - radius);
      graphMaxY = Math.max(graphMaxY, attrs.y + radius);
      framedMinX = Math.min(framedMinX, display.x);
      framedMaxX = Math.max(framedMaxX, display.x);
      framedMinY = Math.min(framedMinY, display.y);
      framedMaxY = Math.max(framedMaxY, display.y);
    }

    if (!Number.isFinite(graphMinX)) return;

    const bbox = this.renderer.getCustomBBox() || this.renderer.getBBox();
    const graphWidth = bbox.x[1] - bbox.x[0] || 1;
    const graphHeight = bbox.y[1] - bbox.y[0] || 1;
    const groupWidth = Math.max(graphMaxX - graphMinX, graphWidth * 0.15);
    const groupHeight = Math.max(graphMaxY - graphMinY, graphHeight * 0.15);
    const dimensions = this.renderer.getDimensions();
    const correction = getCorrectionRatio(
      { width: dimensions.width, height: dimensions.height },
      { width: graphWidth, height: graphHeight }
    );
    const ratio =
      ((groupHeight / groupWidth < dimensions.height / dimensions.width
        ? groupWidth
        : groupHeight) /
        Math.max(graphWidth, graphHeight)) *
      correction;

    this.animateCamera(
      {
        ...this.renderer.getCamera().getState(),
        angle: 0,
        x: (framedMinX + framedMaxX) / 2,
        y: (framedMinY + framedMaxY) / 2,
        ratio: Math.min(1, Math.max(0.12, ratio * 1.18)),
      },
      animate
    );
  },

  handleSlash(event) {
    if (event.key !== "/" || event.metaKey || event.ctrlKey || event.altKey) return;
    const active = document.activeElement;
    if (
      active &&
      (["INPUT", "TEXTAREA", "SELECT"].includes(active.tagName) || active.isContentEditable)
    ) {
      return;
    }
    if (!this.searchInput) return;
    event.preventDefault();
    this.searchInput.focus();
  },

  handleSearchKey(event) {
    if (event.key === "Enter") {
      event.preventDefault();
      const node = this.bestMatch;
      if (node && !node.missing) {
        window.location.assign("/package/" + encodeURIComponent(node.package));
      }
    } else if (event.key === "Escape") {
      event.preventDefault();
      if (this.searchInput) this.searchInput.value = "";
      this.bestMatch = null;
      this.fitHome(true);
    }
  },

  handleSearchInput() {
    if (!this.searchInput || !this.payload) return;
    const query = this.searchInput.value.trim().toLowerCase();
    if (!query) {
      this.bestMatch = null;
      this.fitHome(true);
      return;
    }

    const ranked = (this.payload.nodes || [])
      .map((node) => {
        const label = String(node.label || "").toLowerCase();
        let rank = null;
        if (label === query) rank = 0;
        else if (label.startsWith(query)) rank = 1;
        else if (label.includes(query)) rank = 2;
        else if (this.isSubsequence(query, label)) rank = 3;
        if (rank === null) return null;
        return { node, rank, label };
      })
      .filter(Boolean)
      .sort((left, right) => {
        if (left.rank !== right.rank) return left.rank - right.rank;
        if (left.label.length !== right.label.length) {
          return left.label.length - right.label.length;
        }
        return left.label.localeCompare(right.label);
      });

    const best = ranked[0] ? ranked[0].node : null;
    this.bestMatch = best;
    if (best) {
      this.selectNode(best.id, { frame: true });
    } else if (this.graph) {
      this.graph.forEachNode((node) => {
        this.renderer.setNodeState(node, { dimmed: true, activePath: false, selected: false });
      });
      this.graph.forEachEdge((edge) => {
        this.renderer.setEdgeState(edge, { dimmed: true, activePath: false });
      });
      this.renderer.refresh({ skipIndexation: true });
    }
  },

  isSubsequence(query, target) {
    let queryIndex = 0;
    for (let index = 0; index < target.length && queryIndex < query.length; index += 1) {
      if (target[index] === query[queryIndex]) queryIndex += 1;
    }
    return queryIndex === query.length;
  },

  showTooltip(nodeId, eventPayload) {
    if (!this.tooltip || !this.graph || !this.graph.hasNode(nodeId)) return;
    const attrs = this.graph.getNodeAttributes(nodeId);
    const header = document.createElement("div");
    header.className = "graph-tooltip-header";
    const name = document.createElement("span");
    name.className = "graph-tooltip-name";
    name.textContent = attrs.label;
    const version = document.createElement("span");
    version.className = "graph-tooltip-version";
    version.textContent = attrs.version || "not published";
    header.append(name, version);
    const summary = document.createElement("p");
    summary.className = "graph-tooltip-summary";
    summary.textContent = attrs.missing
      ? this.missingDescription(attrs)
      : attrs.summary || "No description available";
    this.tooltip.replaceChildren(header, summary);
    this.tooltip.hidden = false;

    const stageRect = this.el.getBoundingClientRect();
    const tooltipRect = this.tooltip.getBoundingClientRect();
    const original = eventPayload?.original;
    const relativeX = original ? original.clientX - stageRect.left : eventPayload?.x || 0;
    const relativeY = original ? original.clientY - stageRect.top : eventPayload?.y || 0;
    let left = relativeX + 14;
    let top = relativeY + 14;
    if (left + tooltipRect.width > stageRect.width - 8) {
      left = relativeX - tooltipRect.width - 14;
    }
    if (top + tooltipRect.height > stageRect.height - 8) {
      top = relativeY - tooltipRect.height - 14;
    }
    left = Math.max(8, Math.min(left, Math.max(8, stageRect.width - tooltipRect.width - 8)));
    top = Math.max(8, Math.min(top, Math.max(8, stageRect.height - tooltipRect.height - 8)));
    this.tooltip.style.left = left + "px";
    this.tooltip.style.top = top + "px";
  },

  hideTooltip() {
    if (this.tooltip) this.tooltip.hidden = true;
  },

  missingDescription(attrs) {
    if (attrs.meta && attrs.meta.reason === "no_matching_release") {
      return "No published release matches this constraint.";
    }
    return "This package is referenced but not published in luxpkgs.";
  },

  updateInspector(nodeId) {
    if (!this.panel) return;
    const node = this.nodeById.get(nodeId);
    if (!node) return;
    const isDependents = this.el.dataset.kind === "dependents";
    const kindLabel = this.kindLabel(node.kind, isDependents);
    const setText = (selector, value) => {
      const element = this.panel.querySelector(selector);
      if (element) element.textContent = value;
    };
    setText("[data-inspector-kind]", kindLabel);
    setText("[data-inspector-version]", node.version || "unresolved");
    setText("[data-inspector-name]", node.label);
    setText(
      "[data-inspector-summary]",
      node.missing
        ? this.missingDescription({ meta: node.meta || {} })
        : node.summary || "No description available"
    );
    setText(
      "[data-inspector-constraint]",
      node.id === this.rootId ? "root package" : node.constraint || "any version"
    );
    let role = "";
    if (node.id === this.rootId) {
      role = this.rootRoleSummary(isDependents);
    } else if (node.missing) {
      role = node.meta && node.meta.reason === "no_matching_release"
        ? "No matching release"
        : "Package not published";
    } else {
      const distance = (node.depth || 0) <= 1 ? "Direct" : "Transitive";
      role = distance + " " + kindLabel.toLowerCase();
    }
    setText("[data-inspector-meta]", role);

    const link = this.panel.querySelector("[data-inspector-link]");
    if (link) {
      if (node.missing) {
        link.hidden = true;
      } else {
        link.hidden = false;
        link.setAttribute("href", "/package/" + encodeURIComponent(node.package));
      }
    }
  },

  kindLabel(kind, isDependents) {
    if (kind === "root") return "Root package";
    if (kind === "missing") return "Not in registry";
    if (kind === "build") return isDependents ? "Build dependent" : "Build dependency";
    return isDependents ? "Runtime dependent" : "Runtime dependency";
  },

  rootRoleSummary(isDependents) {
    const edges = this.payload.edges || [];
    if (isDependents) {
      const count = edges.filter((edge) => edge.to === this.rootId).length;
      return count + " direct " + (count === 1 ? "dependent" : "dependents");
    }
    const direct = edges.filter((edge) => edge.from === this.rootId);
    const runtime = direct.filter((edge) => edge.kind === "runtime").length;
    const build = direct.filter((edge) => edge.kind === "build").length;
    return runtime + " runtime, " + build + " build direct";
  },
};

export default PackageGraph;
