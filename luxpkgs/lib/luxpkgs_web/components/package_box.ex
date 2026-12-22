defmodule LuxpkgsWeb.PackageBox do
  use LuxpkgsWeb, :html

  alias Luxpkgs.Packages

  attr :name, :string, required: true
  attr :description, :string, default: ""
  attr :version, :string
  attr :download_count, :integer, default: 0
  attr :status, :atom, default: :active
  attr :released_at, :any, default: nil
  attr :featured, :boolean, default: false
  attr :signal_label, :string, default: nil
  attr :signal_kind, :atom, default: nil

  def package(assigns) do
    ~H"""
    <.link
      navigate={~p"/package/#{@name}"}
      class="group h-full focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
    >
      <div class="h-full flex flex-col bg-base-100 border border-base-300 rounded-box hover:border-primary/40 transition-colors duration-200 p-6">
        <div class="space-y-4">
          <div class="flex items-start justify-between">
            <div class="flex flex-wrap items-center gap-2">
              <h2 class="text-lg font-semibold text-base-content group-hover:text-primary transition-colors">
                {@name}
              </h2>
              <span :if={@featured} class="badge badge-primary badge-sm gap-1">
                <.icon name={:star} type={:outline} class="w-3 h-3" /> Featured
              </span>
              <span :if={@status == :hidden} class="badge badge-warning badge-sm">Hidden</span>
              <span :if={@status == :removed} class="badge badge-error badge-sm">Removed</span>
            </div>
            <div class="bg-primary/10 text-primary border border-primary/20 px-2 py-1 text-xs font-mono">
              {if @version, do: "v#{@version}", else: "—"}
            </div>
          </div>

          <p class="flex-1 text-base-content/70 text-sm leading-relaxed min-h-12 line-clamp-2">
            {if @description != "", do: @description, else: "No description available"}
          </p>

          <div class="pt-3 border-t border-base-300 flex flex-wrap items-center justify-between gap-x-3 gap-y-1.5 text-xs text-base-content/70">
            <div class="flex items-center space-x-2">
              <.icon name={:download} type={:outline} class="w-3 h-3" />
              <span>{format_count(@download_count)} downloads</span>
            </div>
            <div :if={@released_at} class="flex items-center space-x-1.5">
              <.icon name={:clock} type={:outline} class="w-3 h-3" />
              <span>{format_date(@released_at)}</span>
            </div>
          </div>

          <div :if={@signal_label} class="flex">
            <span class={[
              "badge badge-soft badge-sm signal-badge",
              @signal_kind == :ecosystem && "is-ecosystem",
              @signal_kind == :similar && "is-similar"
            ]}>
              {@signal_label}
            </span>
          </div>
        </div>
      </div>
    </.link>
    """
  end

  defp format_date(nil), do: "-"
  defp format_date(%DateTime{} = date), do: Calendar.strftime(date, "%b %d, %Y")
  defp format_date(%NaiveDateTime{} = date), do: Calendar.strftime(date, "%b %d, %Y")

  attr :packages, :list, required: true
  attr :new_packages, :list, default: []
  attr :featured, :list, default: []
  attr :total_count, :integer, required: true

  def packages(assigns) do
    ~H"""
    <div class="py-16 bg-base-200">
      <div class="page-container max-w-7xl">
        <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between mb-4">
          <div>
            <h2 class="text-2xl lg:text-3xl font-bold text-base-content">Packages</h2>
            <p class="text-base-content/70 mt-2">
              Browse by downloads, upload date, or maintainer picks.
            </p>
          </div>
          <.link
            navigate={~p"/packages"}
            class="text-sm font-medium text-primary hover:underline transition-colors"
          >
            All {@total_count} packages
          </.link>
        </div>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-3 mb-16">
          <.package_board
            id="most-downloaded"
            title="Most Downloaded"
            icon={:download}
            header_class="bg-secondary text-secondary-content"
            packages={@packages}
            metric={:downloads}
          />
          <.package_board
            id="new-packages"
            title="New Packages"
            icon={:package}
            header_class="bg-success text-success-content"
            packages={@new_packages}
            metric={:relative_time}
          />
          <.package_board
            id="featured-packages"
            title="Featured Packages"
            icon={:star}
            header_class="bg-primary text-primary-content"
            packages={@featured}
            metric={:downloads_and_date}
          />
        </div>

        <!-- Call to Action -->
        <div class="text-center">
          <div class="bg-base-100 border border-base-300 rounded-box py-16 px-8">
            <h3 class="text-2xl font-bold text-base-content mb-4">
              Ready to explore more packages?
            </h3>
            <p class="text-base-content/70 mb-8 max-w-md mx-auto">
              Browse our complete collection of Lua packages and find the perfect tools for your project.
            </p>
            <.link
              navigate={~p"/packages"}
              class="btn btn-primary px-8"
            >
              <.icon name={:folder} type={:outline} class="w-5 h-5 mr-2" /> View All Packages
            </.link>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :icon, :atom, required: true
  attr :header_class, :string, required: true
  attr :packages, :list, required: true
  attr :metric, :atom, default: :downloads

  def package_board(assigns) do
    ~H"""
    <section id={@id} class="overflow-hidden rounded-box border border-base-300 bg-base-100">
      <div class={["flex items-center gap-2 px-4 py-3", @header_class]}>
        <span class="flex size-8 shrink-0 items-center justify-center rounded-full bg-black/10">
          <.icon name={@icon} type={:outline} class="size-5" />
        </span>
        <span class="text-lg font-bold">{@title}</span>
      </div>

      <%= if @packages == [] do %>
        <p class="px-4 py-6 text-sm text-base-content/70">No packages yet.</p>
      <% else %>
        <ul class="divide-y divide-base-300">
          <li :for={package <- @packages}>
            <.link
              navigate={~p"/package/#{package.name}"}
              class="flex items-start justify-between gap-3 px-4 py-3 hover:bg-base-200 focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-primary transition-colors"
            >
              <div class="min-w-0 flex-1">
                <div class="flex flex-wrap items-baseline gap-x-2">
                  <span class="truncate font-semibold text-base-content">{package.name}</span>
                  <span class="font-mono text-xs text-base-content/60">
                    {Packages.latest_version(package) || "-"}
                  </span>
                </div>
                <p class="mt-1 line-clamp-1 text-xs text-base-content/70">
                  {package.summary || ""}
                </p>
              </div>
              <span class="flex shrink-0 self-stretch flex-col justify-between text-right text-xs tabular-nums text-base-content/70">
                <%= case @metric do %>
                  <% :relative_time -> %>
                    <span class="block whitespace-nowrap">
                      Uploaded {relative_time(package.inserted_at)}
                    </span>
                  <% :downloads -> %>
                    <span class="block whitespace-nowrap">
                      <span class="font-mono">{format_number(total_downloads(package))}</span>
                      downloads
                    </span>
                  <% :downloads_and_date -> %>
                    <span class="block whitespace-nowrap">
                      <span class="font-mono">{format_number(total_downloads(package))}</span>
                      downloads
                    </span>
                    <span class="block whitespace-nowrap">
                      Updated {relative_time(Packages.latest_release_date(package))}
                    </span>
                <% end %>
              </span>
            </.link>
          </li>
        </ul>
      <% end %>
    </section>
    """
  end

  defp total_downloads(package) do
    Enum.sum(for release <- package.releases, do: release.download_count)
  end

  defp format_number(number) when is_integer(number) do
    number
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  defp relative_time(%DateTime{} = date) do
    seconds = max(DateTime.diff(DateTime.utc_now(), date, :second), 0)

    cond do
      seconds < 60 -> "just now"
      seconds < 3600 -> plural(div(seconds, 60), "minute")
      seconds < 86_400 -> plural(div(seconds, 3600), "hour")
      div(seconds, 86_400) < 7 -> plural(div(seconds, 86_400), "day")
      div(seconds, 86_400) < 30 -> plural(div(seconds, 604_800), "week")
      div(seconds, 86_400) < 365 -> plural(div(seconds, 2_592_000), "month")
      true -> plural(div(seconds, 31_536_000), "year")
    end
  end

  defp relative_time(_), do: "-"

  defp plural(1, unit), do: "1 #{unit} ago"
  defp plural(count, unit), do: "#{count} #{unit}s ago"
end
