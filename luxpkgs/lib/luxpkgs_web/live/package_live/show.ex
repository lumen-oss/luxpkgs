defmodule LuxpkgsWeb.PackageLive.Show do
  alias Luxpkgs.Accounts.User
  alias Luxpkgs.Moderation
  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.DependencyConstraint
  alias Luxpkgs.Packages.DependencyGraph
  alias LuxpkgsWeb.PackageGraph
  alias LuxpkgsWeb.RateLimit
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.Components.NotFound
  import LuxpkgsWeb.Markdown, only: [markdown: 1]

  def mount(%{"name" => name}, _session, socket) do
    case Packages.get_package_any(name) do
      nil ->
        {:ok,
         socket
         |> assign(:not_found, true)
         |> assign(:page_title, "Package not found")}

      package ->
        owner? = owner?(socket, package)

        if package.status == :active or owner? do
          {:ok,
           socket
           |> assign(:not_found, false)
           |> assign(:owner, owner?)
           |> assign(:package, Luxpkgs.Repo.preload(package, [:user, :labels]))
           |> assign(:metadata, latest_metadata(package))
           |> assign(:report_state, report_state(socket, package, owner?))
           |> assign(:install_methods_open, false)
           |> assign(:page_title, package.name)}
        else
          {:ok,
           socket
           |> assign(:not_found, true)
           |> assign(:page_title, "Package not found")}
        end
    end
  end

  def handle_event("report_package", params, socket) do
    package = Packages.get_package_any(socket.assigns.package.name)
    user = socket.assigns.current_scope && socket.assigns.current_scope.user

    cond do
      is_nil(package) or package.status != :active ->
        {:noreply, put_flash(socket, :error, "This package is not available for reports.")}

      is_nil(user) ->
        {:noreply, put_flash(socket, :error, "Sign in to report this package.")}

      socket.assigns.owner ->
        {:noreply, put_flash(socket, :error, "You cannot report your own package.")}

      not User.has_totp?(user) ->
        {:noreply,
         put_flash(socket, :error, "Enable two-factor authentication to report packages.")}

      true ->
        submit_report(socket, user, package, params)
    end
  end

  def handle_event("copy_command", _params, socket) do
    {:noreply, put_flash(socket, :info, "Command copied to clipboard!")}
  end

  def handle_event("yank_release", %{"id" => id}, socket) do
    set_release_yanked(socket, id, :yank)
  end

  def handle_event("unyank_release", %{"id" => id}, socket) do
    set_release_yanked(socket, id, :unyank)
  end

  def handle_event("toggle_install_methods", _params, socket) do
    {:noreply, update(socket, :install_methods_open, &(!&1))}
  end

  def handle_event("select_graph_version", %{"version" => version} = params, socket) do
    tab =
      case params["tab"] do
        "dependencies" -> :dependencies
        "dependents" -> :dependents
        _ -> socket.assigns[:tab] || :dependencies
      end

    tab = if tab in [:dependencies, :dependents], do: tab, else: :dependencies

    path =
      PackageGraph.tab_path(
        socket.assigns.package.name,
        tab,
        normalize_version(version)
      )

    {:noreply, push_patch(socket, to: path, replace: true)}
  end

  defp set_release_yanked(socket, id, action) do
    package = socket.assigns.package

    with true <- socket.assigns[:owner] || false,
         %Luxpkgs.Packages.Release{} = release <- Packages.get_release(id),
         true <- release.package_id == package.id,
         {:ok, _release} <- apply_release_action(action, socket, release) do
      # The versions list renders the preloaded releases, so reload the package to show the new state.
      package = Packages.get_package_any(package.name) |> Luxpkgs.Repo.preload([:user, :labels])
      related_packages = Packages.related_packages(package)
      tab = fallback_related_tab(socket.assigns[:tab], related_packages)

      {:noreply,
       socket
       |> assign(:package, package)
       |> assign(:related_packages, related_packages)
       |> assign(:tab, tab)
       |> assign(:metadata, latest_metadata(package))
       |> assign_tab_counts(package, tab, socket.assigns[:version])
       |> put_flash(:info, if(action == :yank, do: "Release yanked.", else: "Release unyanked."))}
    else
      _ ->
        {:noreply, put_flash(socket, :error, "Could not update release.")}
    end
  end

  defp apply_release_action(:yank, socket, release) do
    Packages.yank_release(socket.assigns.current_scope, release)
  end

  defp apply_release_action(:unyank, socket, release) do
    Packages.unyank_release(socket.assigns.current_scope, release)
  end

  defp submit_report(socket, user, package, params) do
    case RateLimit.hit(:report, "user:report:#{user.id}") do
      {:deny, _retry_after} ->
        {:noreply, put_flash(socket, :error, "Too many reports. Try again later.")}

      {:allow, _count} ->
        case Moderation.create_report(user, package, params) do
          {:ok, _report} ->
            {:noreply,
             socket
             |> push_event("close_dialog", %{id: "report_package_modal"})
             |> assign(:report_state, :reported)
             |> put_flash(:info, "Report submitted. A moderator will review it.")}

          {:error, :already_open} ->
            {:noreply,
             socket
             |> push_event("close_dialog", %{id: "report_package_modal"})
             |> assign(:report_state, :reported)
             |> put_flash(:error, "You already have an open report for this package.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Could not submit report. Choose a reason and keep details under 2,000 characters."
             )}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, "Could not submit report.")}
        end
    end
  end

  defp report_state(socket, package, owner?) do
    user = socket.assigns.current_scope && socket.assigns.current_scope.user

    cond do
      package.status != :active or owner? -> :hidden
      is_nil(user) -> :anonymous
      not User.has_totp?(user) -> :totp
      Moderation.open_report?(user, package) -> :reported
      true -> :form
    end
  end

  defp owner?(socket, package) do
    case socket.assigns[:current_scope] do
      %{user: %{id: id}} -> id == package.user_id
      _ -> false
    end
  end

  def handle_params(%{"name" => name} = params, _url, socket) do
    package = socket.assigns[:package]

    related_packages =
      if package, do: Packages.related_packages(package), else: %{ecosystem: [], similar: []}

    tab = params["tab"] |> parse_tab() |> fallback_related_tab(related_packages)
    version = normalize_version(params["version"])

    socket =
      socket
      |> assign(:package_name, name)
      |> assign(:related_packages, related_packages)
      |> assign(:tab, tab)
      |> assign(:version, version)
      |> assign_graph_state(tab, version)
      |> assign_tab_counts(package, tab, version)

    {:noreply, socket}
  end

  defp assign_graph_state(socket, tab, _version) when tab in [:overview, :versions, :related] do
    socket
    |> assign(:graph_payload, nil)
    |> assign(:graph_error, nil)
    |> assign(:graph_versions, [])
    |> assign(:selected_version, nil)
  end

  defp assign_graph_state(socket, tab, version) when tab in [:dependencies, :dependents] do
    case socket.assigns[:package] do
      %{status: :active} = package ->
        versions = active_versions(package)

        case DependencyGraph.fetch(tab, package.name, version) do
          {:ok, payload} ->
            socket
            |> assign(:graph_payload, payload)
            |> assign(:graph_error, nil)
            |> assign(:graph_versions, payload.available_versions)
            |> assign(:selected_version, payload.root_version)

          {:error, reason} ->
            selected = if version in versions, do: version, else: List.first(versions)

            socket
            |> assign(:graph_payload, nil)
            |> assign(:graph_error, reason)
            |> assign(:graph_versions, versions)
            |> assign(:selected_version, selected)
        end

      _package ->
        socket
        |> assign(:graph_payload, nil)
        |> assign(:graph_error, :not_found)
        |> assign(:graph_versions, [])
        |> assign(:selected_version, nil)
    end
  end

  defp assign_tab_counts(socket, %{releases: releases} = package, tab, version) do
    count_version = if tab in [:dependencies, :dependents], do: version, else: nil

    {dependencies, dependents} =
      case DependencyGraph.direct_counts(package, count_version) do
        {:ok, counts} -> {counts.dependencies, counts.dependents}
        {:error, _reason} -> {nil, nil}
      end

    related_count =
      case socket.assigns[:related_packages] do
        %{ecosystem: ecosystem, similar: similar} -> length(ecosystem) + length(similar)
        _ -> 0
      end

    assign(socket, :tab_counts, %{
      versions: length(releases),
      dependencies: dependencies,
      dependents: dependents,
      related: related_count
    })
  end

  defp assign_tab_counts(socket, _package, _tab, _version) do
    assign(socket, :tab_counts, %{versions: 0, dependencies: nil, dependents: nil, related: 0})
  end

  defp parse_tab("dependencies"), do: :dependencies
  defp parse_tab("dependents"), do: :dependents
  defp parse_tab("versions"), do: :versions
  defp parse_tab("related"), do: :related
  defp parse_tab(_tab), do: :overview

  defp fallback_related_tab(:related, %{ecosystem: [], similar: []}), do: :overview
  defp fallback_related_tab(tab, _related_packages), do: tab

  defp normalize_version(version) when is_binary(version) do
    trimmed = String.trim(version)
    if trimmed == "", do: nil, else: trimmed
  end

  defp normalize_version(_version), do: nil

  defp active_versions(package) do
    package.releases
    |> Enum.reject(& &1.yanked_at)
    |> Enum.sort(fn left, right ->
      left_version = to_string(left.version)
      right_version = to_string(right.version)

      case DependencyConstraint.compare_versions(left_version, right_version) do
        :gt -> true
        :lt -> false
        :eq -> {left_version, left.id} > {right_version, right.id}
        :error -> left_version > right_version
      end
    end)
    |> Enum.map(&to_string(&1.version))
  end

  defp last_update_date(package) do
    case Packages.latest_release(package) do
      nil -> package.updated_at
      release -> release.inserted_at
    end
  end

  defp format_date(date) do
    case date do
      %DateTime{} -> Calendar.strftime(date, "%B %d, %Y")
      %NaiveDateTime{} -> Calendar.strftime(date, "%B %d, %Y")
      _ -> "Unknown"
    end
  end

  defp latest_version(package) do
    case Packages.latest_release(package) do
      nil -> "-"
      release -> "v#{release.version}"
    end
  end

  defp latest_release(package), do: Packages.latest_release(package)

  defp description_for(package, metadata) do
    [package.description, metadata["detailed"]]
    |> Enum.find(&(is_binary(&1) and String.valid?(&1) and String.trim(&1) != ""))
  end

  defp latest_metadata(package) do
    case latest_release(package) do
      nil -> %{}
      release -> release.metadata || %{}
    end
  end

  @max_fact_length 80
  @max_dependency_length 120
  @max_platforms 8

  defp lua_requirement(metadata) do
    bounded_string(metadata["lua"], @max_fact_length) ||
      metadata
      |> Map.get("dependencies", [])
      |> List.wrap()
      |> Enum.find_value(fn dependency ->
        if is_binary(dependency) and String.starts_with?(dependency, "lua ") do
          bounded_string(dependency, @max_dependency_length)
        end
      end)
  end

  @platform_labels %{
    "linux" => "Linux",
    "macosx" => "macOS",
    "windows" => "Windows",
    "unix" => "Unix"
  }

  defp platforms(metadata) do
    metadata
    |> Map.get("platforms", [])
    |> List.wrap()
    |> Enum.reject(&(is_binary(&1) and String.starts_with?(&1, "!")))
    |> Enum.map(&bounded_string(Map.get(@platform_labels, &1, &1), @max_fact_length))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_platforms)
  end

  defp build_label("builtin"), do: nil
  defp build_label(build), do: bounded_string(build, @max_fact_length)

  defp safe_url(url) when is_binary(url) do
    if String.valid?(url) do
      case URI.new(url) do
        {:ok, %URI{scheme: scheme, host: host}}
        when scheme in ["http", "https"] and is_binary(host) and host != "" ->
          url

        _ ->
          nil
      end
    end
  end

  defp safe_url(_url), do: nil

  defp related_count_label(1), do: "Showing 1 package"
  defp related_count_label(count), do: "Showing #{count} packages"

  @max_labels 6
  @max_label_length 24

  defp labels(%{labels: labels}) do
    labels
    |> Enum.map(fn label ->
      %{
        name: label.name,
        slug: label.slug,
        kind: label.kind,
        display_name: bounded_string(label.name, @max_label_length)
      }
    end)
    |> Enum.reject(&is_nil(&1.display_name))
    |> Enum.sort_by(fn label -> label.kind != :ecosystem end)
    |> Enum.take(@max_labels)
  end

  @max_external_dependencies 10

  defp external_dependencies(metadata) do
    metadata
    |> Map.get("external_dependencies", [])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.map(&external_dependency/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_external_dependencies)
  end

  defp external_dependency(dependency) do
    case bounded_string(Map.get(dependency, "name"), @max_fact_length) do
      nil ->
        nil

      name ->
        detail =
          [dependency["header"], dependency["library"]]
          |> Enum.map(&bounded_string(&1, @max_dependency_length))
          |> Enum.reject(&is_nil/1)
          |> Enum.join(", ")

        %{name: name, detail: detail}
    end
  end

  defp bounded_string(value, max_length) when is_binary(value) do
    if String.valid?(value) do
      case String.trim(value) do
        "" -> nil
        value -> truncate_text(value, max_length)
      end
    end
  end

  defp bounded_string(_value, _max_length), do: nil

  defp truncate_text(value, max_length) do
    if String.length(value) > max_length do
      String.slice(value, 0, max_length - 3) <> "..."
    else
      value
    end
  end
end
