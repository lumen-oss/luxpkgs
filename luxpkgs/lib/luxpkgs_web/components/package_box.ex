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
        </div>
      </div>
    </.link>
    """
  end

  defp format_date(%DateTime{} = date), do: Calendar.strftime(date, "%b %d, %Y")
  defp format_date(%NaiveDateTime{} = date), do: Calendar.strftime(date, "%b %d, %Y")

  attr :packages, :map, required: true
  attr :featured, :map, default: []

  def packages(assigns) do
    ~H"""
    <div class="py-16 bg-base-200">
      <div class="page-container max-w-7xl">
        <!-- Featured Packages Section -->
        <div id="featured-packages" class="mb-16">
          <div class="text-center mb-12">
            <div class="flex items-center justify-center space-x-4 mb-6">
              <div class="w-8 h-px bg-primary"></div>
              <h2 class="text-3xl font-bold text-base-content">Featured Packages</h2>
              <div class="w-8 h-px bg-primary"></div>
            </div>
            <p class="text-base-content/70 max-w-2xl mx-auto">
              Discover the most popular packages in our ecosystem
            </p>
          </div>

          <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6">
            <%= for package <- @featured do %>
              <.package
                name={package.name}
                version={Packages.latest_version(package)}
                released_at={Packages.latest_release_date(package)}
                download_count={Enum.sum(for r <- package.releases, do: r.download_count)}
                description={package.summary || ""}
                featured={not is_nil(package.featured_at)}
              />
            <% end %>
          </div>
        </div>

        <!-- Most Recent Updates Section -->
        <div id="recent-updates" class="mb-16">
          <div class="text-center mb-12">
            <div class="flex items-center justify-center space-x-4 mb-6">
              <div class="w-8 h-px bg-secondary"></div>
              <h2 class="text-3xl font-bold text-base-content">Recent Updates</h2>
              <div class="w-8 h-px bg-secondary"></div>
            </div>
            <p class="text-base-content/70 max-w-2xl mx-auto">
              Stay up to date with the latest package releases and improvements
            </p>
          </div>

          <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6">
            <%= for package <- recent_packages(@packages, @featured) do %>
              <.package
                name={package.name}
                version={Packages.latest_version(package)}
                released_at={Packages.latest_release_date(package)}
                download_count={Enum.sum(for r <- package.releases, do: r.download_count)}
                description={package.summary || ""}
                featured={not is_nil(package.featured_at)}
              />
            <% end %>
          </div>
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

  defp recent_packages(packages, featured) do
    featured_ids = MapSet.new(featured, & &1.id)

    packages
    |> Enum.reject(&MapSet.member?(featured_ids, &1.id))
    |> Enum.take(4)
  end
end
