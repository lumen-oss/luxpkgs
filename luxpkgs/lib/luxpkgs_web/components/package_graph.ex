defmodule LuxpkgsWeb.PackageGraph do
  use LuxpkgsWeb, :html

  attr :payload, :map, default: nil
  attr :error, :atom, default: nil
  attr :tab, :atom, required: true, values: [:dependencies, :dependents]
  attr :versions, :list, default: []
  attr :selected_version, :string, default: nil

  def workspace(assigns) do
    payload = assigns.payload
    root = root_node(payload)

    assigns =
      assigns
      |> assign(:root_node, root)
      |> assign(
        :search_label,
        if(assigns.tab == :dependencies, do: "Search dependencies", else: "Search dependents")
      )
      |> assign(
        :search_title,
        if(assigns.tab == :dependencies,
          do: "Search dependencies, then press Enter to open the best match",
          else: "Search dependents, then press Enter to open the best match"
        )
      )
      |> assign(
        :runtime_label,
        if(assigns.tab == :dependencies, do: "Runtime dependency", else: "Runtime dependent")
      )
      |> assign(
        :build_label,
        if(assigns.tab == :dependencies, do: "Build dependency", else: "Build dependent")
      )
      |> assign(
        :empty_message,
        if(assigns.tab == :dependencies,
          do: "No dependencies found for this release.",
          else: "No dependents found for this release."
        )
      )
      |> assign(:graph_aria_label, graph_aria_label(payload, assigns.tab))
      |> assign(:role_summary, role_summary(payload, assigns.tab))

    ~H"""
    <div
      id={"package-graph-#{@tab}"}
      data-graph-panel
      data-kind={@tab}
      class="overflow-hidden bg-base-100"
    >
      <div class="flex flex-col gap-2.5 border-b border-base-300 p-3 sm:flex-row sm:items-center">
        <label class="input input-sm input-bordered flex flex-1 items-center gap-2 bg-base-100">
          <.icon name={:search} type={:outline} class="size-4 opacity-50" />
          <input
            data-graph-search
            type="search"
            class="grow"
            placeholder={@search_label}
            title={@search_title}
            aria-label={@search_label}
            disabled={is_nil(@payload)}
          />
          <kbd class="kbd kbd-xs">/</kbd>
        </label>
        <div class="flex items-center gap-2">
          <form
            id={"package-graph-controls-#{@tab}"}
            phx-change="select_graph_version"
            class="flex items-center gap-2"
          >
            <input type="hidden" name="tab" value={@tab} />
            <label class="flex items-center gap-2 whitespace-nowrap text-xs text-base-content/60">
              <span>Version</span>
              <select
                name="version"
                data-version-select
                class="select select-sm select-bordered bg-base-100"
                aria-label="Root package version"
                disabled={@versions == []}
              >
                <option :if={@versions == []} value="">No releases</option>
                <option
                  :for={version <- @versions}
                  value={version}
                  selected={version == @selected_version}
                >
                  {version}
                </option>
              </select>
            </label>
          </form>
          <button
            type="button"
            data-graph-fit
            class="btn btn-ghost btn-sm border border-base-300"
            disabled={is_nil(@payload)}
          >
            Fit graph
          </button>
        </div>
      </div>

      <%= if @payload do %>
        <div class="grid lg:grid-cols-[minmax(0,1fr)_17rem]">
          <div>
            <div
              id="package-graph-stage"
              phx-hook="PackageGraph"
              data-graph-stage
              data-kind={@tab}
              data-graph-payload={Jason.encode!(@payload)}
              role="img"
              aria-label={@graph_aria_label}
              class="graph-stage relative h-[300px] overflow-hidden bg-base-200/40 sm:h-[420px]"
            >
              <div id="package-graph-canvas" phx-update="ignore" class="absolute inset-0"></div>
              <div data-tooltip class="graph-tooltip" hidden></div>
              <p
                :if={@payload.edges == []}
                class="pointer-events-none absolute inset-x-4 bottom-4 text-center text-sm text-base-content/60"
              >
                {@empty_message}
              </p>
            </div>
            <div
              data-graph-fallback
              hidden
              class="flex min-h-[300px] flex-col gap-3 bg-base-200/40 p-4 sm:min-h-[420px]"
            >
              <div>
                <p class="font-medium text-base-content">Graph rendering is unavailable</p>
                <p class="mt-1 text-sm text-base-content/70">
                  This browser does not support WebGL2. Use the package list below.
                </p>
              </div>
              <ul class="space-y-1.5 text-sm">
                <li :for={node <- @payload.nodes}>
                  <%= if node.missing do %>
                    <span class="text-base-content/60">{node.label} is not published</span>
                  <% else %>
                    <.link
                      navigate={~p"/package/#{node.package}"}
                      class="text-primary hover:underline"
                    >
                      {node.label}
                    </.link>
                    <span class="font-mono text-xs text-base-content/60">{node.version}</span>
                    <span :if={node.constraint} class="font-mono text-xs text-base-content/60">
                      ({node.constraint})
                    </span>
                  <% end %>
                </li>
              </ul>
            </div>
            <.legend tab={@tab} runtime_label={@runtime_label} build_label={@build_label} />
            <ul class="sr-only" aria-label={"#{@tab} package list"}>
              <li :for={node <- @payload.nodes}>
                <%= if node.missing do %>
                  {node.label} is not published
                <% else %>
                  <.link navigate={~p"/package/#{node.package}"}>{node.label}</.link>
                  {node.version}
                  <span :if={node.constraint}>({node.constraint})</span>
                <% end %>
              </li>
            </ul>
          </div>

          <aside
            class="border-t border-base-300 bg-base-100 p-4 lg:border-l lg:border-t-0"
            aria-label="Selected package inspector"
          >
            <div class="flex items-center justify-between gap-2">
              <span data-inspector-kind class="badge badge-primary badge-outline badge-sm">
                Root package
              </span>
              <span
                data-inspector-version
                class="font-mono text-[11px] text-base-content/60"
              >
                {@root_node.version}
              </span>
            </div>
            <h2
              data-inspector-name
              class="mt-2.5 font-display text-lg font-bold text-base-content"
            >
              {@root_node.label}
            </h2>
            <p
              data-inspector-summary
              class="mt-1.5 text-sm leading-relaxed text-base-content/70"
            >
              {@root_node.summary || "No description available"}
            </p>
            <dl class="mt-4 space-y-2 border-t border-base-300 pt-3 text-xs">
              <div class="flex items-start justify-between gap-3">
                <dt class="text-base-content/55">Constraint</dt>
                <dd
                  data-inspector-constraint
                  class="text-right font-mono text-[11px] text-base-content/80"
                >
                  root package
                </dd>
              </div>
              <div class="flex items-start justify-between gap-3">
                <dt class="shrink-0 text-base-content/55">Graph role</dt>
                <dd data-inspector-meta class="text-right text-base-content/80">
                  {@role_summary}
                </dd>
              </div>
            </dl>
            <.link
              navigate={~p"/package/#{@root_node.package}"}
              data-inspector-link
              class="btn btn-soft btn-primary btn-sm mt-4 w-full"
            >
              Open package page
            </.link>
          </aside>
        </div>
      <% else %>
        <div class="flex min-h-64 flex-col items-center justify-center gap-2 bg-base-200/40 p-6 text-center">
          <.icon name={:alert_triangle} type={:outline} class="size-5 text-warning" />
          <p class="font-medium text-base-content">{error_title(@error)}</p>
          <p class="text-sm text-base-content/70">{error_message(@error, @tab)}</p>
        </div>
      <% end %>
    </div>
    """
  end

  defp legend(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-x-3 gap-y-1.5 border-t border-base-300 bg-base-100 px-3 py-2 text-[11px] text-base-content/70">
      <span class="flex items-center gap-1.5">
        <span class="legend-dot is-root"></span>Root package
      </span>
      <span class="flex items-center gap-1.5">
        <span class="legend-dot"></span>{@runtime_label}
      </span>
      <span class="flex items-center gap-1.5">
        <span class="legend-dot is-build"></span>{@build_label}
      </span>
      <span class="flex items-center gap-1.5">
        <span class="legend-dot is-missing"></span>Not in registry
      </span>
    </div>
    """
  end

  def tab_path(package_name, :overview, _version), do: ~p"/package/#{package_name}"

  def tab_path(package_name, :versions, _version), do: ~p"/package/#{package_name}?tab=versions"

  def tab_path(package_name, :related, _version), do: ~p"/package/#{package_name}?tab=related"

  def tab_path(package_name, tab, version) when tab in [:dependencies, :dependents] do
    query = [tab: Atom.to_string(tab)]

    query =
      if is_binary(version) and version != "", do: query ++ [version: version], else: query

    ~p"/package/#{package_name}?#{query}"
  end

  def tab_path(package_name, _tab, _version), do: ~p"/package/#{package_name}"

  defp root_node(nil), do: nil
  defp root_node(payload), do: Enum.find(payload.nodes, &(&1.id == payload.root_id))

  defp role_summary(nil, _tab), do: ""

  defp role_summary(%{edges: edges, root_id: root_id}, :dependencies) do
    direct = Enum.filter(edges, &(&1.from == root_id))
    runtime = Enum.count(direct, &(&1.kind == :runtime))
    build = Enum.count(direct, &(&1.kind == :build))
    "#{runtime} runtime, #{build} build direct"
  end

  defp role_summary(%{edges: edges, root_id: root_id}, :dependents) do
    count = Enum.count(edges, &(&1.to == root_id))
    suffix = if count == 1, do: "dependent", else: "dependents"
    "#{count} direct #{suffix}"
  end

  defp graph_aria_label(nil, _tab), do: "Dependency graph unavailable"

  defp graph_aria_label(payload, tab) do
    count = max(length(payload.nodes) - 1, 0)
    label = if tab == :dependencies, do: "dependency", else: "dependent"
    suffix = if count == 1, do: label, else: label <> "s"
    "#{count} #{suffix} in the package graph"
  end

  defp error_title(:no_releases), do: "No active releases"
  defp error_title(:version_not_found), do: "Release not found"
  defp error_title(_error), do: "Graph unavailable"

  defp error_message(:no_releases, _tab), do: "This package has no active releases to graph."

  defp error_message(:version_not_found, _tab),
    do: "The selected version is not available for graphing."

  defp error_message(_error, :dependencies),
    do: "Dependencies are not available for this package."

  defp error_message(_error, :dependents), do: "Dependents are not available for this package."
end
