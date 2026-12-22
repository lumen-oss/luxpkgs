defmodule LuxpkgsWeb.PackageLive.Index do
  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.Labels
  use LuxpkgsWeb, :live_view

  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  def handle_params(params, _url, socket) do
    # Convert simple params to Flop format
    flop_params = convert_to_flop_params(params)

    case Packages.list_packages_paginated(flop_params) do
      {:ok, {packages, meta}} ->
        {:noreply, assign_package_list(socket, packages, meta, params)}

      {:error, meta} ->
        {:noreply, assign_package_list(socket, [], meta, params)}
    end
  end

  def handle_event("update_filter", params, socket) do
    # Clean up empty values
    clean_params =
      params
      |> Enum.reject(fn {key, value} -> value == "" or String.starts_with?(key, "_") end)
      |> Map.new()

    {:noreply, push_patch(socket, to: ~p"/packages?#{clean_params}")}
  end

  defp assign_package_list(socket, packages, meta, params) do
    catalog_count = if packages == [], do: Packages.count_visible()

    socket
    |> assign(:packages, packages)
    |> assign(:meta, meta)
    |> assign(:params, params)
    |> assign(:filtered, filtered?(params))
    |> assign(:catalog_count, catalog_count)
    |> assign(:related_search, related_search(params, packages))
  end

  defp filtered?(params) do
    value = params["search"]
    is_binary(value) and value != ""
  end

  defp available_package_count(0), do: "No packages have been published yet."
  defp available_package_count(1), do: "1 package is available."
  defp available_package_count(count), do: "#{count} packages are available."

  # Convert simple URL params to Flop format
  defp convert_to_flop_params(params) do
    flop_params = %{}

    # Handle filters
    flop_params =
      case build_filters(params) do
        [] -> flop_params
        filters -> Map.put(flop_params, :filters, filters)
      end

    # Handle sorting
    flop_params =
      case params["sort"] do
        "name" ->
          flop_params
          |> Map.put(:order_by, [:name])
          |> Map.put(:order_directions, [:asc])

        "downloads" ->
          flop_params
          |> Map.put(:order_by, [:downloads])
          |> Map.put(:order_directions, [:desc])

        _ ->
          flop_params
          |> Map.put(:order_by, [:inserted_at])
          |> Map.put(:order_directions, [:desc])
      end

    # Handle pagination
    flop_params =
      if page = params["page"] do
        Map.put(flop_params, :page, String.to_integer(page))
      else
        flop_params
      end

    flop_params
  end

  defp build_filters(params) do
    %{search: search, author: author, labels: labels} = parse_search_query(params["search"])

    search_filters =
      if search != "", do: [%{field: :search, op: :ilike, value: search}], else: []

    author_filters =
      if author, do: [%{field: :author, op: :==, value: author}], else: []

    label_filters = Enum.map(labels, &%{field: :label, op: :==, value: &1})

    search_filters ++ author_filters ++ label_filters
  end

  defp parse_search_query(search) when is_binary(search) do
    {terms, author, labels} =
      search
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce({[], nil, []}, fn token, {terms, author, labels} ->
        case String.split(token, ":", parts: 2) do
          [key, value] when value != "" ->
            case String.downcase(key) do
              "author" ->
                {terms, value, labels}

              "label" ->
                case Labels.slugify(value) do
                  "" -> {[token | terms], author, labels}
                  slug -> {terms, author, [slug | labels]}
                end

              _ ->
                {[token | terms], author, labels}
            end

          _ ->
            {[token | terms], author, labels}
        end
      end)

    %{
      search: terms |> Enum.reverse() |> Enum.join(" "),
      author: author,
      labels: labels |> Enum.reverse() |> Enum.uniq()
    }
  end

  defp parse_search_query(_search), do: %{search: "", author: nil, labels: []}

  defp related_search(params, packages) do
    %{search: search, author: author, labels: labels} = parse_search_query(params["search"])

    if search != "" and is_nil(author) and labels == [] do
      case Packages.get_package(search) do
        nil ->
          nil

        package ->
          related = Packages.related_packages(package)
          exclude_ids = MapSet.new(packages, & &1.id)
          cards = related_search_cards(related, exclude_ids)

          if cards == [], do: nil, else: %{package: package, cards: cards}
      end
    end
  end

  defp related_search_cards(related, exclude_ids) do
    ecosystem =
      related.ecosystem
      |> Enum.reject(&MapSet.member?(exclude_ids, &1.id))
      |> Enum.map(&{&1, :ecosystem, "Same ecosystem"})

    similar =
      related.similar
      |> Enum.reject(&MapSet.member?(exclude_ids, &1.id))
      |> Enum.map(&{&1, :similar, "Similar purpose"})

    take_ecosystem = Enum.take(ecosystem, 3)
    take_similar = Enum.take(similar, 3)
    remaining = 6 - length(take_ecosystem) - length(take_similar)

    extra_ecosystem =
      ecosystem
      |> Enum.drop(length(take_ecosystem))
      |> Enum.take(remaining)

    remaining = remaining - length(extra_ecosystem)

    extra_similar =
      similar
      |> Enum.drop(length(take_similar))
      |> Enum.take(remaining)

    cards = take_ecosystem ++ extra_ecosystem ++ take_similar ++ extra_similar

    packages =
      cards
      |> Enum.map(fn {package, _kind, _label} -> package end)
      |> Luxpkgs.Repo.preload(:releases)
      |> Map.new(&{&1.id, &1})

    Enum.map(cards, fn {package, signal_kind, signal_label} ->
      %{
        package: Map.fetch!(packages, package.id),
        signal_kind: signal_kind,
        signal_label: signal_label
      }
    end)
  end

  defp preview_owner(%{user: %{username: username}}) when is_binary(username), do: username
  defp preview_owner(_package), do: "unknown"

  defp preview_metadata(package) do
    case Luxpkgs.Packages.latest_release(package) do
      nil -> %{}
      release when is_map(release.metadata) -> release.metadata
      _ -> %{}
    end
  end

  defp preview_license(package) do
    metadata = preview_metadata(package)

    case metadata["license"] || metadata[:license] do
      value when is_binary(value) and value != "" -> value
      _ -> "-"
    end
  end

  defp preview_lua(package) do
    metadata = preview_metadata(package)

    case metadata["lua"] || metadata[:lua] do
      value when is_binary(value) and value != "" ->
        value

      _ ->
        dependencies = metadata["dependencies"] || metadata[:dependencies] || []

        Enum.find_value(List.wrap(dependencies), "-", fn
          dependency when is_binary(dependency) ->
            case String.trim(dependency) do
              "lua " <> constraint -> String.trim(constraint)
              _ -> nil
            end

          _ ->
            nil
        end)
    end
  end

  defp preview_version(package) do
    case Luxpkgs.Packages.latest_release(package) do
      nil -> "-"
      release -> to_string(release.version)
    end
  end

  defp preview_date(package) do
    case Luxpkgs.Packages.latest_release_date(package) || package.inserted_at do
      %DateTime{} = date -> Calendar.strftime(date, "%b %d, %Y")
      %NaiveDateTime{} = date -> Calendar.strftime(date, "%b %d, %Y")
      _ -> "-"
    end
  end

  defp preview_downloads(package) do
    package.releases
    |> List.wrap()
    |> Enum.map(& &1.download_count)
    |> Enum.sum()
  end

  defp preview_labels(package) do
    package.labels
    |> List.wrap()
    |> Enum.sort_by(&(&1.kind != :ecosystem))
  end
end
