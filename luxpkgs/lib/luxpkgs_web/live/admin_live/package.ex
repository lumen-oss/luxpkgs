defmodule LuxpkgsWeb.AdminLive.Package do
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.AdminComponents

  alias Luxpkgs.Accounts
  alias Luxpkgs.Admin.PackageSource
  alias Luxpkgs.Admin.Permissions
  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.Metadata
  alias LuxpkgsWeb.Admin.SourceHighlighter
  alias Luxpkgs.Packages.Package, as: PackageSchema
  alias Luxpkgs.Repo
  alias LuxpkgsWeb.AdminAuth

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if Permissions.can?(socket.assigns.current_admin, :view_package) do
      case Packages.get_package_by_id(id) do
        nil ->
          {:ok,
           socket
           |> assign(:not_found, true)
           |> assign(:page_title, "Package not found")}

        %PackageSchema{} = package ->
          package = Repo.preload(package, :user)
          selected = List.last(package.releases)

          {:ok,
           socket
           |> assign(:not_found, false)
           |> assign(:package, package)
           |> assign(:selected_release, selected)
           |> assign_source(selected)
           |> assign(:owner_search, "")
           |> assign(:owner_results, [])
           |> assign(:selected_owner_id, nil)
           |> assign(:page_title, "#{package.name} · Admin")}
      end
    else
      {:ok,
       socket
       |> put_flash(:error, "You do not have permission to view packages.")
       |> redirect(to: ~p"/admin")}
    end
  end

  @impl true
  def handle_event("select_release", %{"release" => id}, socket) do
    case Enum.find(socket.assigns.package.releases, &(to_string(&1.id) == id)) do
      nil -> {:noreply, socket}
      release -> {:noreply, select_release(socket, release)}
    end
  end

  def handle_event("navigate_release", %{"direction" => direction}, socket)
      when direction in ["prev", "next"] do
    releases = socket.assigns.package.releases
    current = socket.assigns.selected_release
    index = Enum.find_index(releases, &(&1.id == current.id)) || 0
    target_index = if direction == "prev", do: index - 1, else: index + 1

    case Enum.at(releases, target_index) do
      nil -> {:noreply, socket}
      release -> {:noreply, select_release(socket, release)}
    end
  end

  def handle_event("moderate", %{"action" => action}, socket)
      when action in ["hide", "unhide", "remove", "restore", "feature", "unfeature"] do
    if action == "remove" and not AdminAuth.destructive_fresh?(socket) do
      {:noreply,
       socket
       |> put_flash(:error, "Verify your second factor before removing a package.")
       |> redirect(to: ~p"/admin/verify")}
    else
      package = Packages.get_package_by_id(socket.assigns.package.id)

      case moderate(action, socket.assigns.current_admin, package) do
        {:ok, _package} ->
          {:noreply,
           socket
           |> put_flash(:info, "Package updated.")
           |> reload_package()}

        {:error, :insufficient_permissions} ->
          {:noreply, put_flash(socket, :error, "You do not have permission to do that.")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Could not update the package.")}
      end
    end
  end

  def handle_event("search_owners", params, socket) do
    term = params |> Map.get("owner_search", "") |> to_string() |> String.trim()
    selected = params["owner_id"]

    results =
      if byte_size(term) >= 2 do
        Accounts.list_users(search: term, status: "active", page: 1).users
        |> Enum.take(8)
      else
        []
      end

    {:noreply,
     socket
     |> assign(:owner_search, term)
     |> assign(:owner_results, results)
     |> assign(:selected_owner_id, selected)}
  end

  def handle_event("transfer", %{"owner_id" => owner_id}, socket) do
    if not AdminAuth.destructive_fresh?(socket) do
      {:noreply,
       socket
       |> put_flash(:error, "Verify your second factor before transferring a package.")
       |> redirect(to: ~p"/admin/verify")}
    else
      target =
        case Integer.parse(to_string(owner_id || "")) do
          {id, ""} -> Accounts.get_user(id)
          _ -> nil
        end

      if is_nil(target) do
        {:noreply, put_flash(socket, :error, "Choose a new owner.")}
      else
        case Packages.transfer_package(
               socket.assigns.current_admin,
               socket.assigns.package,
               target
             ) do
          {:ok, _package} ->
            {:noreply,
             socket
             |> put_flash(:info, "Ownership transferred to #{target.username}.")
             |> assign(:owner_search, "")
             |> assign(:owner_results, [])
             |> assign(:selected_owner_id, nil)
             |> reload_package()}

          {:error, :insufficient_permissions} ->
            {:noreply, put_flash(socket, :error, "You do not have permission to do that.")}

          {:error, :invalid_owner} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Only packages owned by a deleted account can be transferred."
             )}

          {:error, :invalid_target} ->
            {:noreply, put_flash(socket, :error, "Choose a different active user.")}

          {:error, :suspended_target} ->
            {:noreply,
             put_flash(socket, :error, "You cannot transfer a package to a suspended user.")}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, "Could not transfer the package.")}
        end
      end
    end
  end

  def handle_event("transfer", _params, socket) do
    {:noreply, put_flash(socket, :error, "Choose a new owner.")}
  end

  defp moderate("hide", admin, package), do: Packages.hide_package(admin, package)
  defp moderate("unhide", admin, package), do: Packages.unhide_package(admin, package)
  defp moderate("remove", admin, package), do: Packages.remove_package(admin, package)
  defp moderate("restore", admin, package), do: Packages.restore_package(admin, package)
  defp moderate("feature", admin, package), do: Packages.feature_package(admin, package)
  defp moderate("unfeature", admin, package), do: Packages.unfeature_package(admin, package)

  defp reload_package(socket) do
    package =
      Packages.get_package_by_id(socket.assigns.package.id)
      |> Repo.preload(:user)

    selected =
      Enum.find(package.releases, &(&1.id == socket.assigns.selected_release.id)) ||
        List.last(package.releases)

    socket
    |> assign(:package, package)
    |> assign(:selected_release, selected)
    |> assign_source(selected)
  end

  defp select_release(socket, release) do
    socket
    |> assign(:selected_release, release)
    |> assign_source(release)
  end

  defp read_source(nil), do: {:error, :no_release}
  defp read_source(release), do: PackageSource.read(release)

  defp assign_source(socket, release) do
    source = read_source(release)

    source_lines =
      case source do
        {:ok, %{content: content, kind: kind}} -> SourceHighlighter.lines(content, kind)
        _ -> []
      end

    assign(socket,
      source: source,
      source_lines: source_lines,
      metadata: Metadata.read(release)
    )
  end

  defp kind_label(:rockspec), do: "rockspec"
  defp kind_label(:lux_toml), do: "lux.toml"
  defp kind_label(_kind), do: "source"

  defp error_label(:no_release), do: "This package has no releases."
  defp error_label(:too_large), do: "The source file is larger than 2 MB."
  defp error_label(:unreadable), do: "The source file could not be read."
  defp error_label(_reason), do: "The source file is missing."

  defp render_source_lines(lines) do
    lines
    |> Enum.with_index(1)
    |> Enum.map_join(fn {tokens, index} ->
      ~s(<span data-ln="#{index}" class="source-line">#{render_tokens(tokens)}</span>)
    end)
    |> Phoenix.HTML.raw()
  end

  defp render_tokens(tokens) do
    Enum.map_join(tokens, fn {type, text} ->
      escaped = text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

      case token_class(type) do
        nil -> escaped
        class -> ~s(<span class="#{class}">#{escaped}</span>)
      end
    end)
  end

  defp token_class(:comment), do: "text-base-content/70 italic"
  defp token_class(:string), do: "text-success"
  defp token_class(:number), do: "text-warning"
  defp token_class(:keyword), do: "text-primary"
  defp token_class(:operator), do: "text-accent"
  defp token_class(_type), do: nil

  defp downloads(package),
    do: Enum.sum(for release <- package.releases, do: release.download_count)

  defp release_count(%{releases: releases}) when length(releases) == 1, do: "1 release"
  defp release_count(package), do: "#{length(package.releases)} releases"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_scope={@current_scope}
      current_admin={@current_admin}
      active={:packages}
    >
      <%= if @not_found do %>
        <div class="panel p-10 text-center">
          <h1 class="text-xl font-semibold">Package not found</h1>
          <p class="mt-2 text-base-content/70">This package no longer exists.</p>
          <.link navigate={~p"/admin/packages"} class="btn btn-sm mt-6">Back to packages</.link>
        </div>
      <% else %>
        <div id="admin-package-viewer" phx-hook="ReleaseNavigation" class="space-y-6">
          <div>
            <.link navigate={~p"/admin/packages"} class="link link-hover text-sm">
              ← Back to packages
            </.link>
          </div>

          <% lua_number = Metadata.lua(@metadata) %>
          <% platforms = Metadata.platforms(@metadata) %>
          <% build_type = Metadata.build(@metadata) %>

          <div class="space-y-4">
            <div class="flex flex-wrap items-start justify-between gap-4">
              <div class="flex flex-wrap items-center gap-3">
                <h1 class="text-2xl font-bold">{@package.name}</h1>
                <span class={status_badge(@package.status)}>{status_label(@package.status)}</span>
                <span :if={@package.featured_at} class="badge badge-primary badge-sm md:badge-md">
                  Featured
                </span>
              </div>

              <div class="flex items-center gap-2">
                <div class="dropdown dropdown-end">
                  <button
                    type="button"
                    popovertarget="package_actions_menu"
                    style="anchor-name: --package_actions_menu"
                    class="btn btn-sm"
                    aria-haspopup="menu"
                  >
                    <.icon name={:dots_vertical} type={:outline} class="size-4" /> Actions
                  </button>
                  <ul
                    popover
                    id="package_actions_menu"
                    style="position: fixed; margin: 0; position-anchor: --package_actions_menu; position-area: bottom span-left;"
                    class="dropdown-content menu rounded-box z-50 w-56 bg-base-100 p-2 shadow"
                  >
                    <li :if={
                      @package.status in [:active, :removed] and
                        Permissions.can?(@current_admin, :hide_package)
                    }>
                      <button
                        phx-click="moderate"
                        phx-value-action="hide"
                        phx-disable-with="Hiding..."
                        onclick="package_actions_menu.hidePopover()"
                      >
                        <.icon name={:eye_off} type={:outline} class="size-4" /> Hide
                      </button>
                    </li>
                    <li :if={
                      @package.status == :hidden and
                        Permissions.can?(@current_admin, :unhide_package)
                    }>
                      <button
                        phx-click="moderate"
                        phx-value-action="unhide"
                        phx-disable-with="Unhiding..."
                        onclick="package_actions_menu.hidePopover()"
                      >
                        <.icon name={:eye} type={:outline} class="size-4" /> Unhide
                      </button>
                    </li>
                    <li :if={
                      @package.status in [:active, :hidden] and
                        Permissions.can?(@current_admin, :remove_package)
                    }>
                      <button
                        class="text-error"
                        aria-haspopup="dialog"
                        onclick="remove_package_modal.showModal(); package_actions_menu.hidePopover()"
                      >
                        <.icon name={:trash} type={:outline} class="size-4" /> Remove
                      </button>
                    </li>
                    <li :if={
                      @package.status == :removed and
                        Permissions.can?(@current_admin, :restore_package)
                    }>
                      <button
                        phx-click="moderate"
                        phx-value-action="restore"
                        phx-disable-with="Restoring..."
                        onclick="package_actions_menu.hidePopover()"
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
                        phx-click="moderate"
                        phx-value-action="feature"
                        phx-disable-with="Featuring..."
                        onclick="package_actions_menu.hidePopover()"
                      >
                        <.icon name={:star} type={:outline} class="size-4" /> Feature
                      </button>
                    </li>
                    <li :if={
                      @package.featured_at && Permissions.can?(@current_admin, :feature_package)
                    }>
                      <button
                        phx-click="moderate"
                        phx-value-action="unfeature"
                        phx-disable-with="Unfeaturing..."
                        onclick="package_actions_menu.hidePopover()"
                      >
                        <.icon name={:star_off} type={:outline} class="size-4" /> Unfeature
                      </button>
                    </li>
                  </ul>
                </div>

                <.confirm_modal
                  :if={
                    @package.status in [:active, :hidden] and
                      Permissions.can?(@current_admin, :remove_package)
                  }
                  id="remove_package_modal"
                  title="Remove package?"
                >
                  <p class="text-sm text-base-content/80">
                    This removes the package from public listings and API access. You can restore it later.
                  </p>
                  <:confirm>
                    <button
                      type="button"
                      phx-click="moderate"
                      phx-value-action="remove"
                      phx-disable-with="Removing..."
                      onclick="remove_package_modal.close()"
                      class="btn btn-error"
                    >
                      Remove package
                    </button>
                  </:confirm>
                </.confirm_modal>
              </div>
            </div>

            <dl class="grid grid-cols-2 gap-x-6 gap-y-3 sm:grid-cols-3 xl:grid-cols-5">
              <div>
                <dt class="text-xs text-base-content/70">Owner</dt>
                <dd class="mt-0.5 text-sm font-medium">{@package.user.username}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/70">Releases</dt>
                <dd class="mt-0.5 text-sm font-medium">{length(@package.releases)}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/70">Downloads</dt>
                <dd class="mt-0.5 text-sm font-medium">{format_count(downloads(@package))}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/70">Created</dt>
                <dd class="mt-0.5 text-sm font-medium">
                  <.relative_time at={@package.inserted_at} />
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/70">Updated</dt>
                <dd class="mt-0.5 text-sm font-medium">
                  <.relative_time at={@package.updated_at} />
                </dd>
              </div>
              <div :if={@metadata["license"]}>
                <dt class="text-xs text-base-content/70">License</dt>
                <dd class="mt-0.5 text-sm font-medium">{@metadata["license"]}</dd>
              </div>
              <div :if={lua_number}>
                <dt class="text-xs text-base-content/70">Lua</dt>
                <dd class="mt-0.5 font-mono text-sm font-medium">{lua_number}</dd>
              </div>
              <div :if={platforms != []}>
                <dt class="text-xs text-base-content/70">Platforms</dt>
                <dd class="mt-0.5 text-sm font-medium">{Enum.join(platforms, ", ")}</dd>
              </div>
              <div :if={build_type}>
                <dt class="text-xs text-base-content/70">Build</dt>
                <dd class="mt-0.5 text-sm font-medium">{build_type}</dd>
              </div>
            </dl>
          </div>

          <section
            :if={
              @package.user.provider == "deleted" and
                Permissions.can?(@current_admin, :transfer_ownership)
            }
            id="transfer-package"
            class="rounded-box border border-warning/40 bg-warning/10 p-4"
          >
            <h2 class="font-semibold">Ownership</h2>
            <p class="mt-1 text-sm text-base-content/70">
              This package was left by a deleted account. Transfer it to an active user.
            </p>

            <.form
              for={%{}}
              id="transfer-package-form"
              phx-change="search_owners"
              phx-submit="transfer"
              class="mt-4 space-y-3"
            >
              <input
                type="search"
                id="owner-search"
                name="owner_search"
                value={@owner_search}
                phx-debounce="300"
                placeholder="Search username, email or name"
                aria-label="Search new owner"
                class="input input-bordered w-full bg-base-100"
              />

              <p
                :if={@owner_search != "" and byte_size(@owner_search) < 2}
                class="text-sm text-base-content/70"
              >
                Type at least two characters.
              </p>

              <p
                :if={byte_size(@owner_search) >= 2 and @owner_results == []}
                class="text-sm text-base-content/70"
              >
                No active users found.
              </p>

              <fieldset :if={@owner_results != []} class="space-y-1">
                <legend class="sr-only">New owner</legend>
                <label
                  :for={user <- @owner_results}
                  id={"owner-option-#{user.id}"}
                  class="flex cursor-pointer items-center gap-3 panel p-3 text-sm"
                >
                  <input
                    type="radio"
                    name="owner_id"
                    value={user.id}
                    checked={to_string(@selected_owner_id) == to_string(user.id)}
                    class="radio radio-sm"
                  />
                  <span>
                    <span class="font-semibold">{user.username}</span>
                    <span class="ml-2 text-base-content/70">{user.email}</span>
                  </span>
                </label>
              </fieldset>

              <button
                type="submit"
                id="transfer-submit"
                phx-disable-with="Transferring..."
                disabled={is_nil(@selected_owner_id)}
                class="btn btn-sm btn-primary"
              >
                Transfer package
              </button>
            </.form>
          </section>

          <div class="grid items-start gap-6 lg:grid-cols-2">
            <section class="order-1 panel min-w-0 lg:order-1">
              <header class="flex flex-wrap items-center justify-between gap-3 border-b border-base-300 p-4">
                <div class="flex items-center gap-2">
                  <h2 class="font-semibold">Source</h2>
                  <span :if={match?({:ok, _}, @source)} class="badge badge-ghost badge-sm md:badge-md">
                    {kind_label(elem(@source, 1).kind)}
                  </span>
                </div>
              </header>

              <%= case @source do %>
                <% {:ok, source} -> %>
                  <div class="border-b border-base-300 px-4 py-2 text-xs text-base-content/70">
                    {source.filename}
                  </div>
                  <div
                    class="max-h-[50vh] overflow-auto bg-base-200/40 p-4 font-mono text-xs leading-5 lg:max-h-[70vh]"
                    role="region"
                    aria-label={"Source of #{source.filename}"}
                    tabindex="0"
                  >
                    <code class="source-code block whitespace-pre" phx-no-format>{render_source_lines(@source_lines)}</code>
                  </div>
                <% {:error, reason} -> %>
                  <div class="flex items-center gap-2 px-4 py-3 text-sm text-base-content/70">
                    <.icon name={:file_text} type={:outline} class="size-4 shrink-0" />
                    <span>{error_label(reason)}</span>
                  </div>
              <% end %>
            </section>

            <section class="order-2 min-w-0 space-y-6 lg:order-2">
              <div :if={@package.releases != []} class="panel">
                <header class="flex items-center justify-between gap-3 border-b border-base-300 p-4">
                  <h2 class="font-semibold">Releases</h2>
                  <span class="text-sm text-base-content/70">{release_count(@package)}</span>
                </header>
                <div class="divide-y divide-base-300">
                  <button
                    :for={release <- Enum.reverse(@package.releases)}
                    type="button"
                    phx-click="select_release"
                    phx-value-release={release.id}
                    aria-current={release.id == @selected_release.id && "true"}
                    class={[
                      "flex w-full items-center justify-between gap-3 p-4 text-left text-sm transition-colors hover:bg-base-200/60 cursor-pointer",
                      release.id == @selected_release.id && "bg-base-200/60"
                    ]}
                  >
                    <span class="flex min-w-0 flex-col">
                      <span class="flex flex-wrap items-center gap-2">
                        <span class="font-medium">v{to_string(release.version)}</span>
                        <span :if={release.yanked_at} class="badge badge-warning badge-sm">
                          Yanked
                        </span>
                      </span>
                      <span class="mt-0.5 text-xs text-base-content/70">
                        <.relative_time at={release.inserted_at} />
                      </span>
                    </span>
                    <span class="shrink-0 text-base-content/70">
                      {format_count(release.download_count)} downloads
                    </span>
                  </button>
                </div>
              </div>

              <div class="panel p-4">
                <h2 class="font-semibold">Summary</h2>
                <p class="mt-2 text-sm text-base-content/80">{@package.summary || "No summary"}</p>
              </div>

              <div class="panel p-4">
                <h2 class="font-semibold">Description</h2>
                <p class="mt-2 text-sm text-base-content/80">
                  {@package.description || "No description"}
                </p>
              </div>

              <div
                :if={@package.moderation_note}
                class="rounded-box border border-warning/40 bg-warning/10 p-4"
              >
                <h2 class="font-semibold">Moderation note</h2>
                <p class="mt-2 whitespace-pre-line text-sm">{@package.moderation_note}</p>
              </div>
            </section>
          </div>
        </div>
      <% end %>
    </Layouts.admin>
    """
  end
end
