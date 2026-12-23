defmodule LuxpkgsWeb.AdminLive.Packages do
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.AdminComponents

  alias Luxpkgs.Admin.Permissions
  alias Luxpkgs.Packages
  alias LuxpkgsWeb.AdminAuth

  @impl true
  def mount(_params, _session, socket) do
    if Permissions.can?(socket.assigns.current_admin, :view_packages) do
      {:ok, assign(socket, page_title: "Packages", undo: nil)}
    else
      {:ok,
       socket
       |> put_flash(:error, "You do not have permission to view packages.")
       |> redirect(to: ~p"/admin")}
    end
  end

  @impl true
  def handle_params(params, _url, socket) do
    filters = %{
      search: String.trim(params["q"] || ""),
      status: params["status"] || "all",
      featured: params["featured"] || "all",
      sort: params["sort"] || "updated",
      page: parse_page(params["page"])
    }

    {:noreply,
     socket
     |> assign(load_packages(filters))
     |> assign(:filters, filters)
     |> assign(:params, params)
     |> assign(:undo, nil)}
  end

  @impl true
  def handle_event("filter", params, socket) do
    clean =
      clean_params(params, %{
        "q" => "",
        "status" => "all",
        "featured" => "all",
        "sort" => "updated"
      })

    {:noreply, push_patch(socket, to: ~p"/admin/packages?#{clean}")}
  end

  def handle_event(action, %{"id" => id}, socket)
      when action in ["hide", "unhide", "remove", "restore", "feature", "unfeature"] do
    if action == "remove" and not AdminAuth.destructive_fresh?(socket) do
      {:noreply,
       socket
       |> put_flash(:error, "Verify your second factor before removing a package.")
       |> redirect(to: ~p"/admin/verify")}
    else
      package = Packages.get_package_by_id(id)

      case moderate(action, socket.assigns.current_admin, package) do
        {:ok, _package} ->
          socket = assign(socket, load_packages(socket.assigns.filters))

          case undo_for(action, package) do
            nil ->
              socket = assign(socket, :undo, nil)

              {:noreply, put_flash(socket, :success, success_message(action, package))}

            undo ->
              {:noreply, assign(socket, :undo, undo)}
          end

        {:error, :insufficient_permissions} ->
          {:noreply, put_flash(socket, :error, "You do not have permission to do that.")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Could not update the package.")}
      end
    end
  end

  def handle_event("dismiss_undo", _params, socket) do
    {:noreply, assign(socket, :undo, nil)}
  end

  defp moderate("hide", admin, package), do: Packages.hide_package(admin, package)
  defp moderate("unhide", admin, package), do: Packages.unhide_package(admin, package)
  defp moderate("remove", admin, package), do: Packages.remove_package(admin, package)
  defp moderate("restore", admin, package), do: Packages.restore_package(admin, package)
  defp moderate("feature", admin, package), do: Packages.feature_package(admin, package)
  defp moderate("unfeature", admin, package), do: Packages.unfeature_package(admin, package)

  defp success_message("hide", package), do: "Hidden #{package.name}."
  defp success_message("unhide", package), do: "Package visible|#{package.name} is visible again."

  defp success_message("remove", package),
    do: "Package removed|#{package.name} is in the Removed filter."

  defp success_message("restore", package),
    do: "Package restored|#{package.name} is back in the index."

  defp success_message("feature", package), do: "Featured #{package.name}."
  defp success_message("unfeature", package), do: "Unfeatured #{package.name}."

  defp undo_for("hide", package) do
    %{
      package_id: package.id,
      event: "unhide",
      title: "Package hidden",
      message: "#{package.name} is hidden from the index."
    }
  end

  defp undo_for("feature", package) do
    %{
      package_id: package.id,
      event: "unfeature",
      title: "Package featured",
      message: "#{package.name} is now featured."
    }
  end

  defp undo_for("unfeature", package) do
    %{
      package_id: package.id,
      event: "feature",
      title: "Package unfeatured",
      message: "#{package.name} is no longer featured."
    }
  end

  defp undo_for(_action, _package), do: nil

  defp load_packages(filters) do
    Packages.list_packages_admin(
      search: filters.search,
      status: filters.status,
      featured: filters.featured,
      sort: filters.sort,
      page: filters.page
    )
  end

  defp downloads(package) do
    Enum.sum(for release <- package.releases, do: release.download_count)
  end

  defp filtered?(filters) do
    filters.search != "" or filters.status != "all" or filters.featured != "all" or
      filters.sort != "updated"
  end

  attr :package, :map, required: true
  attr :current_admin, :map, required: true
  attr :dom_scope, :string, required: true

  defp package_actions(assigns) do
    assigns =
      assign(assigns,
        menu_id: "package_menu_#{assigns.dom_scope}_#{assigns.package.id}",
        modal_id: "remove_package_modal_#{assigns.dom_scope}_#{assigns.package.id}"
      )

    ~H"""
    <div class="dropdown dropdown-end">
      <button
        type="button"
        popovertarget={@menu_id}
        style={"anchor-name: --#{@menu_id}"}
        class="btn btn-ghost btn-sm btn-square max-md:size-11"
        aria-label={"Actions for #{@package.name}"}
        aria-haspopup="menu"
      >
        <.icon name={:dots_vertical} type={:outline} class="size-5" />
      </button>
      <ul
        popover
        id={@menu_id}
        style={"position: fixed; margin: 0; position-anchor: --#{@menu_id}; position-area: bottom span-left;"}
        class="dropdown-content menu rounded-box z-50 w-56 bg-base-100 p-2 shadow"
      >
        <li :if={
          @package.status in [:active, :removed] and
            Permissions.can?(@current_admin, :hide_package)
        }>
          <button
            type="button"
            phx-click="hide"
            phx-value-id={@package.id}
            onclick={"#{@menu_id}.hidePopover()"}
          >
            <.icon name={:eye_off} type={:outline} class="size-4" /> Hide
          </button>
        </li>
        <li :if={
          @package.status == :hidden and
            Permissions.can?(@current_admin, :unhide_package)
        }>
          <button
            type="button"
            phx-click="unhide"
            phx-value-id={@package.id}
            onclick={"#{@menu_id}.hidePopover()"}
          >
            <.icon name={:eye} type={:outline} class="size-4" /> Unhide
          </button>
        </li>
        <li :if={
          @package.status in [:active, :hidden] and
            Permissions.can?(@current_admin, :remove_package)
        }>
          <button
            type="button"
            onclick={"#{@modal_id}.showModal(); #{@menu_id}.hidePopover()"}
            aria-haspopup="dialog"
            class="text-error"
          >
            <.icon name={:trash} type={:outline} class="size-4" /> Remove
          </button>
        </li>
        <li :if={
          @package.status == :removed and
            Permissions.can?(@current_admin, :restore_package)
        }>
          <button
            type="button"
            phx-click="restore"
            phx-value-id={@package.id}
            onclick={"#{@menu_id}.hidePopover()"}
          >
            <.icon name={:restore} type={:outline} class="size-4" /> Restore
          </button>
        </li>
        <li :if={
          @package.status != :removed and
            is_nil(@package.featured_at) and
            Permissions.can?(@current_admin, :feature_package)
        }>
          <button
            type="button"
            phx-click="feature"
            phx-value-id={@package.id}
            onclick={"#{@menu_id}.hidePopover()"}
          >
            <.icon name={:star} type={:outline} class="size-4" /> Feature
          </button>
        </li>
        <li :if={@package.featured_at && Permissions.can?(@current_admin, :feature_package)}>
          <button
            type="button"
            phx-click="unfeature"
            phx-value-id={@package.id}
            onclick={"#{@menu_id}.hidePopover()"}
          >
            <.icon name={:star_off} type={:outline} class="size-4" /> Unfeature
          </button>
        </li>
      </ul>

      <.confirm_modal
        :if={
          @package.status in [:active, :hidden] and
            Permissions.can?(@current_admin, :remove_package)
        }
        id={@modal_id}
        title={"Remove #{@package.name}?"}
      >
        <p class="text-sm text-base-content/80">
          This removes {@package.name} from public listings and API access. You can restore it later from the Removed filter.
        </p>
        <:confirm>
          <button
            type="button"
            phx-click="remove"
            phx-value-id={@package.id}
            onclick={"#{@modal_id}.close()"}
            phx-disable-with="Removing..."
            class="btn btn-error"
          >
            Remove package
          </button>
        </:confirm>
      </.confirm_modal>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_scope={@current_scope}
      current_admin={@current_admin}
      active={:packages}
    >
      <div
        :if={@undo}
        id="package-undo"
        phx-hook="CountdownToast"
        data-dismiss-event="dismiss_undo"
        data-dismiss-after="8000"
        class="toast toast-bottom toast-end z-50 max-md:bottom-24"
      >
        <.toast
          kind={:primary}
          icon={:restore}
          title={@undo.title}
          message={@undo.message}
          drain
          close_click="dismiss_undo"
        >
          <:actions>
            <button
              type="button"
              phx-click={@undo.event}
              phx-value-id={@undo.package_id}
              class="mt-2 inline-flex h-[26px] cursor-pointer items-center gap-1.5 rounded border border-primary/30 bg-primary/10 px-2 text-[11px] font-semibold text-primary transition-colors hover:border-primary/40 hover:bg-primary/15 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
              phx-disable-with="Working..."
            >
              Undo
            </button>
          </:actions>
        </.toast>
      </div>

      <div class="space-y-6">
        <div class="flex flex-wrap items-end justify-between gap-4">
          <div>
            <h1 class="text-2xl font-bold">Packages</h1>
            <p class="text-base-content/70">
              Review and moderate published packages.
            </p>
          </div>
          <div class="text-base-content/70">{@total_count} packages</div>
        </div>

        <.filter_disclosure
          id="admin-packages-filters-disclosure"
          count={
            active_filter_count(@filters, %{
              search: "",
              status: "all",
              featured: "all",
              sort: "updated"
            })
          }
        >
          <.form
            for={%{}}
            id="admin-packages-filters"
            phx-change="filter"
            class="grid gap-3 md:grid-cols-[1fr_9rem_9rem_9rem_auto]"
          >
            <input
              type="search"
              name="q"
              value={@filters.search}
              placeholder="Search name, summary or owner"
              aria-label="Search packages"
              class="input input-bordered w-full bg-base-100"
            />
            <select
              name="status"
              aria-label="Filter by status"
              class="select select-bordered w-full bg-base-100"
            >
              <option value="all" selected={@filters.status == "all"}>All statuses</option>
              <option value="active" selected={@filters.status == "active"}>Active</option>
              <option value="hidden" selected={@filters.status == "hidden"}>Hidden</option>
              <option value="removed" selected={@filters.status == "removed"}>Removed</option>
            </select>
            <select
              name="featured"
              aria-label="Filter by featured"
              class="select select-bordered w-full bg-base-100"
            >
              <option value="all" selected={@filters.featured == "all"}>All packages</option>
              <option value="true" selected={@filters.featured == "true"}>Featured</option>
              <option value="false" selected={@filters.featured == "false"}>Not featured</option>
            </select>
            <select
              name="sort"
              aria-label="Sort packages"
              class="select select-bordered w-full bg-base-100"
            >
              <option value="updated" selected={@filters.sort == "updated"}>
                Recently updated
              </option>
              <option value="name" selected={@filters.sort == "name"}>Name A-Z</option>
              <option value="downloads" selected={@filters.sort == "downloads"}>
                Most downloads
              </option>
              <option value="releases" selected={@filters.sort == "releases"}>Most releases</option>
            </select>
            <.link :if={filtered?(@filters)} patch={~p"/admin/packages"} class="btn btn-ghost">
              <.icon name={:x} type={:outline} class="size-4" /> Clear
            </.link>
          </.form>
        </.filter_disclosure>

        <.empty_state
          :if={@packages == []}
          icon={:package}
          title={
            if filtered?(@filters), do: "No packages match these filters.", else: "No packages yet."
          }
          hint={
            if filtered?(@filters),
              do: "Try a different search or clear the filters.",
              else: "Published packages will show up here."
          }
          clear={if filtered?(@filters), do: ~p"/admin/packages"}
        />

        <div :if={@packages != []} class="space-y-3 md:hidden">
          <article
            :for={package <- @packages}
            id={"package-card-#{package.id}"}
            class="panel p-4 transition-colors hover:border-base-content/25"
          >
            <div class="flex items-start justify-between gap-2">
              <div class="min-w-0">
                <.link
                  navigate={~p"/admin/packages/#{package.id}"}
                  class="font-semibold link link-hover"
                >
                  {package.name}
                </.link>
                <p class="mt-1 line-clamp-2 text-sm text-base-content/70">
                  {package.summary}
                </p>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <span :if={package.featured_at} class="badge badge-primary badge-sm">
                  Featured
                </span>
                <span
                  :if={package.status == :active}
                  class="flex items-center gap-1.5 text-xs text-base-content/60"
                >
                  <span class="size-2 rounded-full bg-success" aria-hidden="true"></span> Active
                </span>
                <span :if={package.status != :active} class={status_badge(package.status)}>
                  {status_label(package.status)}
                </span>
                <.package_actions package={package} current_admin={@current_admin} dom_scope="card" />
              </div>
            </div>

            <dl class="mt-3 grid grid-cols-2 gap-x-4 gap-y-2 text-xs text-base-content/70">
              <div>
                <dt class="font-medium text-base-content">Owner</dt>
                <dd class="truncate">{package.user.username}</dd>
              </div>
              <div>
                <dt class="font-medium text-base-content">Releases</dt>
                <dd>{length(package.releases)}</dd>
              </div>
              <div>
                <dt class="font-medium text-base-content">Downloads</dt>
                <dd>{format_count(downloads(package))}</dd>
              </div>
              <div>
                <dt class="font-medium text-base-content">Updated</dt>
                <dd class="whitespace-nowrap"><.relative_time at={package.updated_at} /></dd>
              </div>
            </dl>
          </article>
        </div>

        <div
          :if={@packages != []}
          class="hidden overflow-x-auto panel md:block"
        >
          <table class="table table-pin-cols table-pin-rows">
            <thead>
              <tr>
                <th>Package</th>
                <th>Owner</th>
                <th>Status</th>
                <th>Featured</th>
                <th>Releases</th>
                <th>Downloads</th>
                <th>Updated</th>
                <th><span class="sr-only">Actions</span></th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={package <- @packages}
                id={"package-row-#{package.id}"}
                class="transition-colors hover:bg-base-200/60 focus-within:bg-base-200/60"
              >
                <td>
                  <.link
                    navigate={~p"/admin/packages/#{package.id}"}
                    class="font-semibold link link-hover"
                  >
                    {package.name}
                  </.link>
                  <div class="max-w-xs truncate text-xs text-base-content/70">
                    {package.summary}
                  </div>
                </td>
                <td>{package.user.username}</td>
                <td>
                  <span :if={package.status != :active} class={status_badge(package.status)}>
                    {status_label(package.status)}
                  </span>
                  <span :if={package.status == :active} class="sr-only">Active</span>
                </td>
                <td>
                  <span :if={package.featured_at} class="badge badge-primary">
                    Featured
                  </span>
                  <span :if={is_nil(package.featured_at)}>-</span>
                </td>
                <td>{length(package.releases)}</td>
                <td>{format_count(downloads(package))}</td>
                <td><.relative_time at={package.updated_at} /></td>
                <td class="whitespace-nowrap text-right">
                  <.package_actions package={package} current_admin={@current_admin} dom_scope="row" />
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <.admin_pagination
          page={@page}
          total_pages={@total_pages}
          params={@params}
          path={~p"/admin/packages"}
        />
      </div>
    </Layouts.admin>
    """
  end
end
